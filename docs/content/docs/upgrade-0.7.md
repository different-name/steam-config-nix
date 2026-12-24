---
title: Upgrade from 0.6 to 0.7
weight: 2
---

0.7 renames the module and its file options, and starts games through its own
`steam` command. Most renames fail the rebuild with a message naming the
replacement. The changes under
[Changes without a message](#changes-without-a-message) do not.

## Before you rebuild

Close Steam. The first rebuild clears the launch options 0.6 set in Steam, and
it can only write while Steam is closed.

Keep every app 0.6 configured in your configuration for that first rebuild. 0.7
clears 0.6's launch options only for apps it still configures, and an app you
drop keeps launch options that point at a wrapper that no longer exists.

## Rename the module

```text
- programs.steam.config was renamed to programs.steam-config.
```

Until this is renamed no other message is shown. After it, the rebuild reports
the options below for each app that uses them.

## NixOS needs Steam enabled

```text
- programs.steam-config needs `programs.steam.enable = true`.
```

```nix {filename="configuration.nix"}
{
  programs.steam.enable = true;
  programs.steam-config.enable = true;
}
```

## Start Steam with the module's command

The module installs a `steam` command that takes precedence over Steam's own.
Games get their `env`, `files` and the other launch options only when Steam was
started with it. In a script, autostart entry or unit that starts Steam, use
`${config.programs.steam-config.launcher}/bin/steam`.

## Rename the file options

| 0.6                                              | 0.7                                      |
| ------------------------------------------------ | ---------------------------------------- |
| `files.<location>.place` with `mode = "enforce"` | `files.<location>.overlay`               |
| `place` with `mode = "lock"`                     | `overlay` with `readOnly = true`         |
| `place` with `mode = "seed"`                     | `writeDefault`                           |
| `remove`                                         | `hide`                                   |
| `patch`                                          | `writeKeys`                              |
| `allowOverlay` on a non-Steam app                | `overlay`                                |
| `isHidden` on a non-Steam app                    | `hidden`                                 |
| `package`                                        | `packages.patcher` and `packages.launch` |

`overlay` and `hide` no longer change the game's directory. They are laid over
it for each launch. See [What managing game files changes on
disk]({{< relref "/docs/game-files" >}}). `writeDefault` and `writeKeys` write
to disk at launch, not at rebuild.

An `overlay` entry at the top of the game's directory covers all of it, so
everything the game writes there, saves included, goes to the module's `writes`
directory. List save directories in `passthrough` to keep them in place.

This 0.6 app, from `configuration.nix`:

```nix {eval=false}
{
  programs.steam.config.apps.race-the-sun = {
    id = 253030;
    files.game = {
      place."mods/settings.txt".text = "managed";
      remove = [ "movies/intro.bik" ];
      patch."config.ini" = {
        format = "ini";
        content.Video.Fullscreen = 1;
      };
    };
  };
}
```

becomes:

```nix {filename="configuration.nix"}
{
  programs.steam-config.apps.race-the-sun = {
    id = 253030;
    files.game = {
      overlay."mods/settings.txt".text = "managed";
      hide = [ "movies/intro.bik" ];
      writeKeys."config.ini" = {
        format = "ini";
        content.Video.Fullscreen = 1;
      };
    };
  };
}
```

An app keyed by its ID, such as `apps."253030"`, no longer needs `id`.

## Changes without a message

These fail with a type error or an unknown option, or change behaviour silently:

| 0.6                                                   | 0.7                                  |
| ----------------------------------------------------- | ------------------------------------ |
| `updateBehavior = "always"`                           | `"default"`                          |
| `allowDownloadsWhileRunning = "followGlobal"`         | `"default"`                          |
| `launchOptions.env`, `.args`, `.wrappers`, `.preHook` | `env`, `args`, `wrappers`, `preHook` |
| `launchOptionsStr`                                    | `rawLaunchOptions`                   |
| `files.install`, `removeFiles.*`                      | see the file options above           |

- A `preHook` that edits `game_command` does nothing in 0.7. The hook now gets
  the command line as the string `cmdline`, and `wrappers` and `args` as arrays.
- With the Home Manager module on a NixOS system that also enables the module,
  the Home Manager configuration replaces the NixOS one for that user, and apps
  configured only in NixOS no longer apply to them. Activation prints a warning.
- A non-Steam app's desktop entry is named after its attribute name instead of
  its ID, so a pinned launcher entry for it has to be pinned again.

## What 0.6 left on disk

- Files written by `place` stay in the game's directory as ordinary files, and
  the overlay serves its own copy over them. 0.6 kept the original of each file
  it replaced or patched, and of each file it removed, in
  `~/.local/share/Steam/config/steam-config-nix-backups/<id>/game/` (or
  `prefix/`). Once 0.7 serves a file, delete 0.6's copy and move the original
  back from there if there is one.
- Keep files written with `mode = "seed"`. They may hold your changes, and
  `writeDefault` leaves an existing file alone.
- Keys set by `patch` stay in their files.
- For apps you keep, the values 0.6 set in Steam count as the starting point:
  removing such a setting later leaves 0.6's value in place rather than the one
  Steam had before 0.6.
