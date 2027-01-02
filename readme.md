# steam-config-nix

Declaratively manage Steam and your library on NixOS or Home Manager.

- Launch options
- Systemd integration
- Compatibility tools
- Proton prefix locations
- Beta branches, languages & update behaviour
- Library artwork & desktop entries
- Winetricks verbs
- Game files & mods
- Non-Steam apps

```nix
programs.steam-config = {
  enable = true;

  apps."438100" = {
    name = "VRChat";
    compatTool = "proton_experimental";
    args = [ "--fps=60" ];
  };
};
```

<!-- prettier-ignore -->
> [!NOTE]
> Settings kept in Steam's own files aren't applied until Steam is closed. This is configurable with `onSteamRunning`, which can also close Steam for you. Launch options and game files apply the next time you launch a game.

## Documentation

- [Getting started](https://different-name.github.io/steam-config-nix/docs/)
- [Upgrading from 0.6 to 0.7](https://different-name.github.io/steam-config-nix/docs/upgrade-0.7/)
- [All options](https://different-name.github.io/steam-config-nix/search/)

Generative AI was used for development.
