# Herdr Scrollback Capture

A [herdr](https://herdr.dev) plugin that captures the focused pane's scrollback
and saves it to your Desktop — as a self-contained, colored **HTML** file or as
plain **text**.

## What it does

- Reads the focused pane's scrollback via `herdr pane read`.
- **HTML**: keeps ANSI colors (truecolor included) and renders them to inline
  CSS with [`aha`](https://github.com/theZiz/aha), in a monospace font on a dark
  or light background (see the `theme` setting).
- **Text**: writes the unwrapped scrollback as a `.txt` file.
- Pops a herdr notification telling you where the file landed.

## Requirements

- herdr ≥ 0.7.0
- [`aha`](https://github.com/theZiz/aha) for HTML capture — `brew install aha`
- `jq` (only needed for the `{workspace}` / `{tab}` filename tokens)

## Install

```sh
herdr plugin install alexjsp/herdr-scrollback-capture
```

Or for local development from a clone:

```sh
herdr plugin link /path/to/herdr-scrollback-capture
```

## Actions

| Action id      | Title                     | Output  |
| -------------- | ------------------------- | ------- |
| `capture`      | Save scrollback as HTML   | `.html` |
| `capture-text` | Save scrollback as text   | `.txt`  |

Invoke from the CLI:

```sh
herdr plugin action invoke alexjsp.scrollback-capture.capture
herdr plugin action invoke alexjsp.scrollback-capture.capture-text
```

## Keybindings

Add to `~/.config/herdr/config.toml`, then run `herdr server reload-config`:

```toml
[[keys.command]]
key = "prefix+s"
type = "plugin_action"
command = "alexjsp.scrollback-capture.capture"
description = "save scrollback as HTML"

[[keys.command]]
key = "prefix+shift+s"
type = "plugin_action"
command = "alexjsp.scrollback-capture.capture-text"
description = "save scrollback as text"
```

With the default `ctrl+b` prefix that's `ctrl+b s` (HTML) and
`ctrl+b shift+s` (text).

## Configuration

Optional. Drop a `config` file in the plugin's config dir:

```sh
cp config.example "$(herdr plugin config-dir alexjsp.scrollback-capture)/config"
```

| Setting         | Default                      | Notes                                              |
| --------------- | ---------------------------- | -------------------------------------------------- |
| `output_dir`    | `~/Desktop`                  | Where captures are saved.                          |
| `name_template` | `{workspace} %Y-%m-%d at %H-%M-%S` | strftime placeholders + `{workspace}` / `{tab}`. |
| `theme`         | `auto`                       | HTML background: `auto` \| `dark` \| `light`.      |

`theme = auto` detects the background from the terminal: `COLORFGBG` if the
terminal exports it, otherwise [Ghostty](https://ghostty.org)'s resolved
background color (via `ghostty +show-config`), otherwise dark. On a terminal
`auto` can't probe, set `theme = dark` / `light` explicitly.

All of these can also be overridden per-invocation via environment variables —
`HERDR_SCROLLBACK_DIR`, `HERDR_SCROLLBACK_TEMPLATE`, `HERDR_SCROLLBACK_THEME`,
`HERDR_SCROLLBACK_LINES` (env wins over the config file).
