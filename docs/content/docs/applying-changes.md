---
title: Apply changes while Steam is running
weight: 3
---

A rebuild changes two kinds of setting, and only Steam's own settings have to
wait for Steam.

## Launch options apply at the next launch

`env`, `args`, `wrappers`, `preHook`, `files` and the other options the launch
step reads take effect the next time the game starts through Steam, with Steam
left open. This needs Steam started by the module's `steam` command, see
[Getting started]({{< relref "/docs/getting-started" >}}) and [How launch
options work]({{< relref "/docs/launch-options" >}}).

## Steam's own settings wait for Steam to close

Steam rewrites its configuration files from memory when it exits, so these are
written only while Steam is closed: compatibility tools, non-Steam shortcuts,
per-app settings such as `betaBranch` and `language`, `libraryFolders`, and
client settings such as `desktopUiScale`. A user service,
`steam-config-patcher.service`, writes them at every activation.

`onSteamRunning` sets what the service does when Steam's files differ from your
configuration and Steam is running:

```nix {filename="configuration.nix"}
{
  programs.steam-config.onSteamRunning = "close";
}
```

- `"wait"`, the default: wait for Steam to exit, then write.
- `"close"`: wait for a running game to exit, then close Steam and write.
- `"force-close"`: close Steam and write at once, closing a running game with
  it.
- `"skip"`: write nothing and send a notification. The service writes them the
  next time it runs with Steam closed.

Under Home Manager the option is the same, in `home.nix`. After `"close"` or
`"force-close"` Steam stays closed until you start it again.

## Troubleshooting

### A rebuild did not change Steam's settings

Read the service's log:

```console
$ journalctl --user -u steam-config-patcher.service -b -o cat
steam-config-nix: Steam is running, waiting for it to exit
```

- `Steam is running, waiting for it to exit`: close Steam and the settings are
  written, or set `onSteamRunning = "close"` to have the service close it.
- `Steam is running, its settings are applied on the next activation after it is closed`:
  `onSteamRunning` is `"skip"`. Close Steam and rebuild again.
- `Steam has not been run yet`: there is nothing to write to until Steam has
  started once.
- `<file>: <error>`, with a `could not update <file>` notification: that file
  could not be written, for the reason given.

### A game closed during a rebuild

`"force-close"` closes Steam with the game still running, and the game exits
with it. `"close"` waits for the game to exit first.

### A removed option is still applied

Removing a setting the service writes restores the value it had before the
module first set it. If Steam changed that setting in the meantime, Steam's
value stays.

A removed `env`, `args` or `wrappers` entry is gone at the next launch. Keys set
by `writeKeys` and files written by `writeDefault` stay on disk.

### File changes do not show up

- `files` entries are applied by the launch step each time the game starts
  through Steam, not at rebuild.
- A `writeDefault` file is written only when it is missing, so a changed
  `source` is not written until you delete the file.
- A `writeKeys` target the game has not created yet is skipped until it exists,
  unless `createIfMissing` is set.
- `files.prefix` entries and winetricks verbs wait for the game's Proton prefix,
  which Proton creates at the first launch, so they apply from the second launch
  on.
