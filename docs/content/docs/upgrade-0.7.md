---
title: Upgrade from 0.6 to 0.7
weight: 2
---

0.7 renames the module and its file options, and starts games through its own
`steam` command. A rebuild with a 0.6 configuration fails with messages that
name each change.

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
started with it. Close Steam after the first rebuild and start it again, and in
a script, autostart entry or unit that starts Steam use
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
| `package`                                        | `packages.patcher` and `packages.launch` |

`overlay` and `hide` no longer change the game's directory. They are laid over
it for each launch, see [What managing game files changes on
disk]({{< relref "/docs/game-files" >}}). `writeDefault` and `writeKeys` write
to disk at launch, not at rebuild.

A 0.6 app:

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

The same app in 0.7:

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

## What 0.6 left on disk

- The launch options 0.6 set in Steam are cleared at the first write with Steam
  closed, and the service logs
  `cleared the launch options the previous version set for <id>`.
- Files written by `place` stay in the game's directory as ordinary files. The
  overlay serves its own copy over them, so delete them once you have moved to
  0.7.
- Files moved away by `remove` stay in
  `~/.local/share/Steam/config/steam-config-nix-backups/<id>/game/`. Move them
  back so the game's directory is complete again. `hide` keeps them out of the
  game's view while it is set.
- Keys set by `patch` stay in their files.
