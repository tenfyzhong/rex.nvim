describe("Rex key routing", function()
  local old_rex, bindings, actions, process, focused, forwarded, warnings

  local function press(key, ctx)
    local binding = bindings["ctrl+" .. key]
    assert.is_string(binding.action, "SSH sessions require a named action")
    return actions[binding.action].run(ctx or { session_id = "s", block_id = "b" }, binding.args)
  end

  before_each(function()
    old_rex = _G.rex
    bindings, actions, focused, forwarded, warnings = {}, {}, {}, {}, {}
    process = { foreground = { name = "nvim" } }
    _G.rex = {
      action = function(action)
        actions[action.name] = action
      end,
      bind = function(key, action, args)
        bindings[key] = { action = action, args = args }
      end,
      bindings = function()
        local result = {}
        for key in pairs(bindings) do
          table.insert(result, { key = key })
        end
        return result
      end,
      unbind = function(key)
        if not bindings[key] then
          table.insert(warnings, "nothing is bound to " .. key)
        end
        bindings[key] = nil
      end,
      block = {
        call = function(creator, method, args)
          assert.equals("com.superlogical.terminal", creator)
          assert.equals("process", method)
          return process
        end,
      },
      call = function(method, args)
        assert.equals("block.event", method)
        assert.equals("key", args.event.type)
        table.insert(forwarded, args)
        return {}
      end,
      session = {
        focus_direction = function(args)
          table.insert(focused, args)
          return {}
        end,
      },
    }
  end)
  after_each(function()
    _G.rex = old_rex
  end)
  it("loads without warnings when keys are unbound", function()
    dofile("rex/navigation.lua")
    assert.are.same({}, warnings)
  end)
  it("removes existing bindings before installing navigation actions", function()
    local removed = {}
    for _, key in ipairs({ "h", "j", "k", "l" }) do
      bindings["ctrl+" .. key] = function() end
    end
    local unbind = rex.unbind
    rex.unbind = function(key)
      removed[key] = true
      unbind(key)
    end
    dofile("rex/navigation.lua")
    assert.are.same({
      ["ctrl+h"] = true,
      ["ctrl+j"] = true,
      ["ctrl+k"] = true,
      ["ctrl+l"] = true,
    }, removed)
    assert.are.same({}, warnings)
  end)
  it("sends Ctrl key presses directly to the Neovim block", function()
    dofile("rex/navigation.lua")
    for index, key in ipairs({ "h", "j", "k", "l" }) do
      press(key)
      assert.are.same({
        session_id = "s",
        block_id = "b",
        event = {
          type = "key",
          payload = {
            action = "press",
            key = "key_" .. key,
            mods = "ctrl",
            consumed_mods = "",
            text = "",
            composing = false,
            unshifted_codepoint = string.byte(key),
          },
        },
      }, forwarded[index])
    end
    assert.are.same({}, focused)
    assert.equals(4, #forwarded)
  end)
  it("routes shell keys to directional panes", function()
    process = { foreground = { name = "fish" } }
    dofile("rex/navigation.lua")
    for _, key in ipairs({ "h", "j", "k", "l" }) do
      press(key)
    end
    assert.are.same({
      { session_id = "s", direction = "left" },
      { session_id = "s", direction = "down" },
      { session_id = "s", direction = "up" },
      { session_id = "s", direction = "right" },
    }, focused)
    assert.are.same({}, forwarded)
  end)
  it("recognizes Neovim above an embedded terminal process", function()
    process = { foreground = { name = "fish" }, ancestors = { { name = "nvim" } } }
    dofile("rex/navigation.lua")
    press("h", { session_id = "remote-session", block_id = "remote-block", server = "ssh-host" })
    assert.equals("remote-session", forwarded[1].session_id)
    assert.equals("remote-block", forwarded[1].block_id)
    assert.equals("key_h", forwarded[1].event.payload.key)
    assert.are.same({}, focused)
  end)
  it("reports key delivery errors without moving focus", function()
    rex.call = function()
      return nil, "block unavailable"
    end
    dofile("rex/navigation.lua")
    assert.has_error(function() press("h") end, "block unavailable")
    assert.are.same({}, focused)
  end)
  it("keeps pane navigation available for non-terminal blocks", function()
    process = nil
    dofile("rex/navigation.lua")
    press("h")
    assert.are.same({ { session_id = "s", direction = "left" } }, focused)
  end)
  it("binds a named action that Rex can run for sessions on another server", function()
    process = { foreground = { name = "bash" } }
    dofile("rex/navigation.lua")
    press("l", { session_id = "remote-session", block_id = "remote-block", server = "ssh-host" })
    assert.are.same({ { session_id = "remote-session", direction = "right" } }, focused)
    assert.are.same({}, forwarded)
  end)
  it("moves focus out of a terminal running ssh", function()
    process = { foreground = { name = "ssh" } }
    dofile("rex/navigation.lua")
    press("h")
    assert.are.same({ { session_id = "s", direction = "left" } }, focused)
    assert.are.same({}, forwarded)
  end)
end)
