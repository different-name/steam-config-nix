---
title: Apply changes while Steam is running
weight: 3
---

A rebuild changes two kinds of setting, and only Steam's own settings have to
wait for Steam.

## Launch options apply at the next launch

`env`, `args`, `wrappers`, `preHook`, `files` and the other options the launch
step reads take effect the next time the game starts through Steam. Steam can
stay open. See [How launch options work]({{< relref "/docs/launch-options" >}}).

## Steam's own settings wait for Steam to close

Steam rewrites its configuration files from memory when it exits, so these are
written only while Steam is closed: compatibility tools, non-Steam shortcuts,
per-app settings such as `betaBranch` and `language`, `libraryFolders`, and
client settings such as `desktopUiScale`. A user service,
`steam-config-patcher.service`, writes them at every activation.

`onSteamRunning` sets what the service does when one of them changed and Steam
is running:

```nix {filename="configuration.nix"}
{
  programs.steam-config.onSteamRunning = "close";
}
```

- `"wait"`, the default: wait for Steam to exit, then write
- `"close"`: wait for a running game to exit, then close Steam and write
- `"force-close"`: close Steam and write at once, closing a running game with it
- `"skip"`: write nothing and send a notification. The next activation with
  Steam closed writes them

Under Home Manager the option is the same, in `home.nix`. Steam is not started
again after `"close"` or `"force-close"`.

## Troubleshooting

### A rebuild did not change Steam's settings

The service is waiting for Steam to exit:

```console
$ journalctl --user -u steam-config-patcher.service -b
steam-config-nix: Steam is running, waiting for it to exit
```

Close Steam and the settings are written. With `onSteamRunning = "close"` the
service closes Steam itself.

With `"skip"` the log reads `Steam is running, its settings are applied on the
next activation after it is closed`. Close Steam and rebuild again.

### A game closed during a rebuild

`"force-close"` closes Steam with the game still running, and the game exits
with it. `"close"` waits for the game to exit first.

### A removed option is still applied

Removing an option restores the value the setting had before the module first
set it. If Steam changed that setting in the meantime, Steam's value stays.
Launch options you remove are gone at the next launch.

### File changes do not show up

`files` entries are applied by the launch step each time the game starts through
Steam, not at rebuild. `files.prefix` entries and winetricks verbs wait for the
game's Proton prefix, which Proton creates at the first launch, so they apply
from the second launch on.
