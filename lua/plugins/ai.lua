local pending_commit
local commit_in_progress = false

local conventional_types = {
  build = true,
  chore = true,
  ci = true,
  docs = true,
  feat = true,
  fix = true,
  perf = true,
  refactor = true,
  revert = true,
  style = true,
  test = true,
}

local function command_output(result, fallback)
  local output = vim.trim(table.concat({ result.stderr or "", result.stdout or "" }, "\n"))
  return output ~= "" and output or fallback
end

local function run_git(cwd, args)
  local command = { "git", "-C", cwd }
  vim.list_extend(command, args)

  local result = vim.system(command, { text = true }):wait()
  if result.code ~= 0 then
    return nil, command_output(result, "Git command failed.")
  end

  return result.stdout or ""
end

local function capture_repo_state(root)
  local tree, tree_error = run_git(root, { "write-tree" })
  if not tree then
    return nil, tree_error
  end

  local head = run_git(root, { "rev-parse", "--verify", "-q", "HEAD" })
  local branch = run_git(root, { "symbolic-ref", "--quiet", "HEAD" })

  return {
    root = root,
    tree = vim.trim(tree),
    head = head and vim.trim(head) or "<unborn>",
    branch = branch and vim.trim(branch) or "<detached>",
  }
end

local function same_repo_state(left, right)
  return left.root == right.root and left.tree == right.tree and left.head == right.head and left.branch == right.branch
end

local function staged_resource(data)
  return {
    {
      uri = "git://diff/staged-compact",
      mimetype = "text/plain",
      data = data,
    },
  }
end

local function truncate_patch(patch, max_chars)
  if #patch <= max_chars then
    return patch
  end

  local lines = {}
  local length = 0

  for line in vim.gsplit(patch, "\n", { plain = true }) do
    if vim.fn.strchars(line) > 400 then
      line = vim.fn.strcharpart(line, 0, 400) .. " ... [line truncated]"
    end

    if length + #line + 1 > max_chars then
      table.insert(lines, "... [patch truncated to fit the AI context]")
      break
    end

    table.insert(lines, line)
    length = length + #line + 1
  end

  return table.concat(lines, "\n")
end

local function compact_staged_diff(_, source)
  pending_commit = nil

  local root, root_error = run_git(source.cwd(), { "rev-parse", "--show-toplevel" })
  if not root then
    return staged_resource("Unable to read the Git repository: " .. root_error)
  end
  root = vim.trim(root)

  local before, before_error = capture_repo_state(root)
  if not before then
    return staged_resource("Unable to snapshot the staged changes: " .. before_error)
  end

  local patch, patch_error = run_git(root, {
    "diff",
    "--cached",
    "--no-color",
    "--no-ext-diff",
    "--unified=1",
  })

  if not patch then
    return staged_resource("Unable to read the staged changes: " .. patch_error)
  end

  if vim.trim(patch) == "" then
    return staged_resource(
      "No staged changes were found. Ask the user to stage changes before generating a commit message."
    )
  end

  local stat, stat_error = run_git(root, { "diff", "--cached", "--stat" })
  if not stat then
    return staged_resource("Unable to summarize the staged changes: " .. stat_error)
  end

  local files, files_error = run_git(root, { "diff", "--cached", "--name-status" })
  if not files then
    return staged_resource("Unable to list the staged files: " .. files_error)
  end

  local after, after_error = capture_repo_state(root)
  if not after then
    return staged_resource("Unable to verify the staged changes: " .. after_error)
  end

  if not same_repo_state(before, after) then
    return staged_resource("The staged changes changed while they were being read. Run the command again.")
  end

  pending_commit = after
  local compact_patch = truncate_patch(patch, 60000)

  return staged_resource(table.concat({
    "Staged change summary:",
    stat,
    "Staged files:",
    files,
    "Compact staged patch:",
    compact_patch,
  }, "\n\n"))
end

local function extract_commit_message(response)
  local content = (response.content or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  content = vim.trim(content)
  local message = content:match("^```[ \t]*gitcommit[ \t]*\n(.-)\n```$")

  if not message then
    return nil, "Expected exactly one gitcommit code block; no commit was created."
  end

  message = vim.trim(message)
  if message == "" or message:find("\0", 1, true) then
    return nil, "The AI returned an invalid commit message; no commit was created."
  end

  local subject = message:match("^[^\n]+") or ""
  local commit_type = subject:match("^([a-z]+)")
  local conventional_subject = subject:match("^[a-z]+%([^()\n]+%)!?: .+$") or subject:match("^[a-z]+!?: .+$")
  if subject:match("^%s*#") or not conventional_subject or not conventional_types[commit_type] then
    return nil, "The AI returned a non-conventional commit subject; no commit was created."
  end

  return message
end

local function auto_commit(response)
  local snapshot = pending_commit
  pending_commit = nil

  if commit_in_progress then
    vim.notify("A commit is already in progress.", vim.log.levels.WARN, { title = "AI Commit" })
    return
  end

  if not snapshot then
    vim.notify("No verified staged snapshot is available. Run the command again.", vim.log.levels.WARN, {
      title = "AI Commit",
    })
    return
  end

  local message, message_error = extract_commit_message(response)
  if not message then
    vim.notify(message_error, vim.log.levels.ERROR, { title = "AI Commit" })
    return
  end

  local current, state_error = capture_repo_state(snapshot.root)
  if not current then
    vim.notify(state_error, vim.log.levels.ERROR, { title = "AI Commit" })
    return
  end

  if not same_repo_state(snapshot, current) then
    vim.notify(
      "The staged changes, branch, or HEAD changed while the message was being generated. Run the command again.",
      vim.log.levels.WARN,
      { title = "AI Commit" }
    )
    return
  end

  commit_in_progress = true
  local started, start_error = pcall(function()
    vim.system({ "git", "-C", snapshot.root, "commit", "--file", "-" }, {
      text = true,
      stdin = message .. "\n",
    }, function(result)
      vim.schedule(function()
        commit_in_progress = false

        if result.code == 0 then
          local output = vim.trim(result.stdout or "")
          vim.notify(output ~= "" and output or "Commit created successfully.", vim.log.levels.INFO, {
            title = "AI Commit",
          })
        else
          vim.notify(command_output(result, "Git commit failed."), vim.log.levels.ERROR, { title = "AI Commit" })
        end
      end)
    end)
  end)

  if not started then
    commit_in_progress = false
    vim.notify("Unable to start git commit: " .. tostring(start_error), vim.log.levels.ERROR, { title = "AI Commit" })
  end
end

return {
  {
    "CopilotC-Nvim/CopilotChat.nvim",
    cmd = { "CopilotChat", "CopilotChatCommit" },
    keys = {
      {
        "<leader>am",
        "<cmd>CopilotChatCommit<cr>",
        desc = "AI Commit Staged Changes",
      },
    },
    opts = function(_, opts)
      opts.functions = opts.functions or {}
      opts.functions.staged_diff_compact = {
        group = "copilot",
        uri = "git://diff/staged-compact",
        description = "Retrieves a bounded staged diff suitable for commit-message generation.",
        resolve = compact_staged_diff,
      }

      opts.prompts = opts.prompts or {}
      opts.prompts.Commit = {
        prompt = "Write a commit message for the staged changes using Commitizen convention. Keep the title under 50 characters and wrap the body at 72 characters. Output only one gitcommit fenced code block.",
        resources = { "staged_diff_compact" },
        callback = auto_commit,
      }
    end,
  },
}
