---
title: Getting started
weight: 1
breadcrumbs: false
aliases:
  - /docs/
---

steam-config-nix has a NixOS module and a Home Manager module. If a user has
both enabled, the Home Manager configuration is used for them.

Add the flake to your inputs:

```nix {eval=false}
steam-config-nix = {
  url = "github:different-name/steam-config-nix";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Import the module and enable it, either in NixOS:

```nix {eval=false}
imports = [ inputs.steam-config-nix.nixosModules.default ];

programs.steam.enable = true;
programs.steam-config.enable = true;
```

or in Home Manager:

```nix {eval=false}
imports = [ inputs.steam-config-nix.homeModules.default ];

programs.steam-config.enable = true;
```

## Restarting Steam

After you rebuild for the first time, Steam has to be restarted once, since the
module comes with its own `steam` command that applies launch options and game
files.

If you start Steam from a script or a unit, use
`${config.programs.steam-config.launcher}/bin/steam`.

## Configuring games

```nix
programs.steam-config = {
  # the app ID is in the URL of the store page
  apps."438100" = {
    name = "VRChat";
    compatTool = "proton_experimental";
    args = [ "--fps=60" ];
  };

  # added to your library as a non-Steam game
  nonSteamApps."Vintage Story".target = pkgs.vintagestory;
};
```

## Applying changes

- Launch options and game files apply the next time you launch a game
- Other Steam settings, such as compatibility tools, are written once Steam is
  closed

See `onSteamRunning` for closing Steam when you rebuild.

## Troubleshooting

To see what a game will be launched with:

```console
$ steam-config-launch show 438100
```

To see which of Steam's files were written:

```console
$ journalctl --user -u steam-config-patcher.service
```

Each option is explained in the [options search]({{< search-url >}}). If
something's missing or doesn't work, please
[open an issue](https://github.com/different-name/steam-config-nix/issues).
