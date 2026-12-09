# rex.nvim

Navigate Neovim windows and Rex panes with Ctrl-h/j/k/l. Requires Neovim 0.10+
(`vim.system`) and a Rex version with `rex focus`, Lua actions, and terminal
key input via `com.superlogical.terminal.input`.

Navigation first tries the corresponding Neovim window. At the edge it runs
`rex focus -s "$REX_SESSION" DIRECTION` asynchronously, without wrapping.
Outside Rex it only navigates Neovim. Like rmux.nvim, entering an unmodified
file buffer reloads it while preserving its view; modified, unnamed, and special buffers
are left alone.

## Neovim configuration (lazy.nvim)

```lua
return {
  "tenfyzhong/rex.nvim",
  cond = function()
    return (vim.env.REX_SESSION ~= nil and vim.env.REX_SESSION ~= "")
      or vim.env.TERM_PROGRAM == "rex"
  end,
  opts = {},
  keys = {
    { "<C-h>", function() require("rex").move_left() end, mode = { "n", "t" } },
    { "<C-j>", function() require("rex").move_bottom() end, mode = { "n", "t" } },
    { "<C-k>", function() require("rex").move_top() end, mode = { "n", "t" } },
    { "<C-l>", function() require("rex").move_right() end, mode = { "n", "t" } },
  },
}
```

Disable conflicting navigation plugins (such as rmux.nvim) inside Rex. The
plugin does not install mappings itself. Normal and terminal modes are shown;
insert mode keeps its usual editing keys.

`setup` accepts `executable` (default `"rex"`) and `enabled` (automatic detection
by default, or a boolean override). If Rex is not in PATH, set `executable` to
its full path. For Rex Beta on macOS this is commonly
`/Applications/Rex Beta.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex`.

The public functions are `move_left`, `move_bottom`, `move_top`, `move_right`,
and `move_to("left" | "bottom" | "top" | "right")`. They return a boolean and
`"nvim"`, `"rex"`, `"boundary"`, or `"error"`. `"rex"` means the command was
started; asynchronous failures are reported with `vim.notify`.

## Rex configuration

Load the supplied bridge **after** your other Rex keybindings in
`~/.config/rex/init.lua`:

```lua
dofile(os.getenv("HOME") .. "/.config/nvim/lua/dev/rex.nvim/rex/navigation.lua")
```

Adjust the path to your plugin checkout, then run `rex config check` and
`rex config reload`. The bridge binds a named action so Rex can query the
focused block and move focus on the server that owns the session, including
Rex remote hosts connected over SSH. The action passes keys to a foreground
`nvim`, including an embedded terminal with a Neovim ancestor. To navigate
Neovim splits on a remote Rex host, set up the Neovim mappings and `rex` CLI
there as well.

In a plain `ssh` command running inside a local Rex pane, the bridge sees the
local SSH process. Ctrl-h/j/k/l move between Rex panes in this case. Explicit
client shortcuts or key modes can override these bindings.

## Tests

Install `nvim-lua/plenary.nvim` at `~/.local/share/nvim/lazy/plenary.nvim`, then
run `make test` (Python 3 is also required). Tests cover navigation, buffer
preservation, session detection, command failures, and Rex-side key routing.
Readiness regression tests check mappings without descriptions, with custom
descriptions, and missing mappings. GitHub Actions runs the same suite.

For live acceptance against your installed configurations, run:

```sh
REX_EXECUTABLE=/path/to/rex python3 -m unittest discover -s tests -p 'live_*.py' -v
```

This creates an isolated session, checks Neovim splits, terminal mode, and
round-trip pane navigation through Rex key routing, then removes the session.

To verify routing across Rex servers, also install the Python `websockets`
package and set `REX_TEST_REMOTE_SOCKET` to a local Unix socket forwarded to a
second Rex server via `ssh -L`. The remote test creates its own session on
that server and verifies all four shortcuts through the local Rex action.
