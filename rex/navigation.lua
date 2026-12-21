-- Load after other Rex keybinding plugins in ~/.config/rex/init.lua.
local directions = { h = "left", j = "down", k = "up", l = "right" }
local terminal = "com.superlogical.terminal"
local action = "rex_nvim_navigate"

local function is_nvim(process)
  return process and process.name == "nvim"
end

local function terminal_runs_nvim(ctx)
  local process = rex.block.call(terminal, "process", {
    session_id = ctx.session_id,
    block_id = ctx.block_id,
  })
  if not process then
    return false
  end
  if is_nvim(process.foreground) then
    return true
  end
  for _, ancestor in ipairs(process.ancestors or {}) do
    if is_nvim(ancestor) then
      return true
    end
  end
  return false
end

-- Named actions can run against the server that owns an SSH session.
rex.action({
  name = action,
  title = "Navigate Neovim windows and Rex panes",
  args = { key = "string" },
  run = function(ctx, args)
    local direction = assert(directions[args.key], "Expected navigation key h, j, k or l")
    local _, err
    if terminal_runs_nvim(ctx) then
      -- Deliver the key directly so it cannot trigger this binding again.
      _, err = rex.call("block.event", {
        session_id = ctx.session_id,
        block_id = ctx.block_id,
        event = {
          type = "key",
          payload = {
            action = "press",
            key = "key_" .. args.key,
            mods = "ctrl",
            consumed_mods = "",
            text = "",
            composing = false,
            unshifted_codepoint = string.byte(args.key),
          },
        },
      })
    else
      _, err = rex.session.focus_direction({ session_id = ctx.session_id, direction = direction })
    end
    if err then
      error(err, 0)
    end
  end,
})

for key in pairs(directions) do
  local shortcut = "ctrl+" .. key
  for _, binding in ipairs(rex.bindings()) do
    if not binding.mode and binding.key == shortcut then
      rex.unbind(shortcut)
      break
    end
  end
  rex.bind(shortcut, action, { key = key })
end
