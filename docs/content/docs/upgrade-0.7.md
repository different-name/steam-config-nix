---
title: Upgrading from 0.6 to 0.7
linkTitle: Upgrading to 0.7
url: /docs/upgrade-0.7/
weight: 2
breadcrumbs: false
---

0.7 moves from `programs.steam.config` to `programs.steam-config`, moves several
options, and changes how launch options and files work. It's recommended you
read this page before you switch.

## Updating your configuration

```diff
- programs.steam.config = {
+ programs.steam-config = {
```

Once that's changed, rebuild to see which of your options have been renamed or
removed.

| 0.6                                           | 0.7                                      |
| --------------------------------------------- | ---------------------------------------- |
| `place`                                       | `overlay`                                |
| `place` with `mode = "lock"`                  | `overlay` with `readOnly = true`         |
| `place` with `mode = "seed"`                  | `writeDefault`                           |
| `patch`                                       | `writeKeys`                              |
| `remove`                                      | `hide`                                   |
| `nonSteamApps.<name>.allowOverlay`            | `nonSteamApps.<name>.overlay`            |
| `isHidden`                                    | Removed, Steam ignores it                |
| `updateBehavior = "always"`                   | `"default"`                              |
| `allowDownloadsWhileRunning = "followGlobal"` | `"default"`                              |
| `package`                                     | `packages.patcher` and `packages.launch` |

If 0.6 gave you any rename warnings, change those names too.

## Files

`overlay` and `hide` only apply while the game runs, and the files in its
install directory aren't changed.

Changes the game makes to files from `overlay` are undone at the next launch.
Anything else it writes in the same directories is kept in
`$XDG_DATA_HOME/steam-config-nix` instead.

In this example, `mod.dll` is at the top of the install directory, so the game's
saves would be kept in `$XDG_DATA_HOME/steam-config-nix` too. Adding them to
`passthrough` keeps them where they are:

```nix
programs.steam-config.apps."123456".files.game = {
  overlay."mod.dll".source = ./mod.dll;
  passthrough = [ "Saves" ];
};
```

## Environment variables

Set variables that use `$HOME` in `preHook` now, since values in `env` are no
longer expanded by a shell.

## preHook

`game_command` has been replaced by `cmdline`, which is a string instead of an
array:

```nix
programs.steam-config.apps."123456".preHook = ''
  cmdline="''${cmdline//Launcher.exe/game.exe}"
'';
```

## Rebuilding

Close Steam before you rebuild, and start it again after. 0.7 has its own
`steam` command that Steam has to be started with.

If you start Steam from a script or a unit, use
`${config.programs.steam-config.launcher}/bin/steam`.

Pin desktop entries for non-Steam apps again, since they have new names. If
you've set `name` on a non-Steam app, its systemd target now uses that name.

## Changes made by 0.6

0.7 removes the files placed by 0.6 and puts the original files back. Settings
and non-Steam apps that are no longer in your configuration are removed from
Steam too.

Placed files that have been changed since are left as they are, and so are files
changed by `patch` and files that are now in `writeDefault`.
