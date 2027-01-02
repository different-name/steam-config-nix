{ self, format }:
{
  lib,
  config,
  pkgs,
  osConfig ? null,
  ...
}:
let
  inherit (lib) types;
  inherit
    (import ../lib/context.nix {
      inherit
        lib
        config
        osConfig
        format
        ;
    })
    cfg
    osSteamConfig
    layered
    launchShellPath
    enabledApps
    enabledNonSteamApps
    allApps
    ;

  envLib = import ../lib/env.nix { inherit lib; };
  appModule = lib.modules.importApply ./submodules/app.nix { inherit lib pkgs; };
  filesModule = lib.modules.importApply ./submodules/files.nix { inherit lib pkgs; };

  mkApps =
    kind:
    types.attrsOf (
      types.submoduleWith {
        modules = [
          appModule
          filesModule
        ];
        specialArgs = {
          inherit kind;
          steamConfig = cfg;
        };
      }
    );
in
{
  imports = [
    (lib.mkRemovedOptionModule [ "programs" "steam" "config" ]
      "Use `programs.steam-config` instead, see https://different-name.github.io/steam-config-nix/docs/upgrade-0.7/ to move a 0.6 configuration."
    )
    (lib.mkRemovedOptionModule [ "programs" "steam-config" "package" ]
      "Use `programs.steam-config.packages.patcher` and `programs.steam-config.packages.launch` instead."
    )
  ];

  options.programs.steam-config = {
    enable = lib.mkEnableOption "declarative Steam configuration";

    onSteamRunning = lib.mkOption {
      type = types.enum [
        "wait"
        "close"
        "force-close"
        "skip"
      ];
      default = "wait";
      example = "close";
      description = ''
        What to do when configuration changes need to be written while Steam is running:

        - `"wait"`: wait until Steam is closed, then apply the changes
        - `"close"`: close Steam and apply the changes, once any running games are closed
        - `"force-close"`: close Steam and apply the changes immediately, even if a game is running
        - `"skip"`: leave the changes until the next rebuild or login
      '';
    };

    launchShell = lib.mkOption {
      type = types.path;
      default = if layered then osSteamConfig.launchShell else launchShellPath;
      internal = true;
      visible = false;
    };

    packages = {
      patcher = lib.mkOption {
        type = types.package;
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.steam-config-patcher;
        defaultText = lib.literalMD "`steam-config-patcher` from this flake";
        description = "The steam-config-patcher package to use. It writes the configuration to Steam's files.";
      };

      launch = lib.mkOption {
        type = types.package;
        default =
          if layered then
            osSteamConfig.packages.launch
          else
            self.packages.${pkgs.stdenv.hostPlatform.system}.steam-config-launch;
        defaultText = lib.literalMD "`steam-config-launch` from this flake, or under Home Manager, the value from NixOS if this module is enabled there";
        description = "The steam-config-launch package to use. Steam loads the Steam Overlay into it, so it must be built statically or with the same nixpkgs as Steam.";
      };
    };

    libraryFolders = lib.mkOption {
      type = types.listOf types.path;
      default = [ ];
      example = [ "/mnt/games/SteamLibrary" ];
      description = "Library folders to add to Steam, as in Settings > Storage. Folders that don't exist are created. Removing a folder from this list doesn't delete its games.";
    };

    env = lib.mkOption {
      inherit (envLib) type;
      default = { };
      example = lib.literalExpression ''
        {
          PROTON_ENABLE_WAYLAND = 1;
          TZ = null;
        }
      '';
      description = ''
        Environment variables to set for all Steam and non-Steam apps, including ones that aren't in your configuration. Variables set to `null` are unset. An app's own `env` takes precedence.
      '';
    };

    defaultCompatTool = lib.mkOption {
      type = with types; nullOr (either str package);
      default = null;
      example = "proton_experimental";
      description = ''
        Default compatibility tool, as in Settings > Compatibility. Either the internal name of an installed tool or a package containing one.
      '';
    };

    allowDownloadsWhileRunning = lib.mkOption {
      type = with types; nullOr bool;
      default = null;
      example = true;
      description = ''
        Whether to allow downloads while an app runs, as in Settings > Downloads. If `null`, the setting in Steam isn't changed. Apps can override this with their own `allowDownloadsWhileRunning`.
      '';
    };

    downloadSpeedLimit = lib.mkOption {
      type = with types; nullOr (ints.between 0 100000000);
      default = null;
      example = 80000;
      description = ''
        Download speed limit in kilobits per second, as in Settings > Downloads, where `0` is no limit. If `null`, the setting in Steam isn't changed.
      '';
    };

    displayRatesAsBits = lib.mkOption {
      type = with types; nullOr bool;
      default = null;
      example = false;
      description = ''
        Whether to show download speeds in bits per second instead of bytes. If `null`, the setting in Steam isn't changed.
      '';
    };

    desktopUiScale = lib.mkOption {
      type = with types; nullOr (numbers.between 0.5 2.0);
      default = null;
      example = 1.25;
      description = ''
        Scale of the Steam desktop interface, where `1.0` is the unscaled size. If `null`, the setting in Steam isn't changed.
      '';
    };

    desktopEntries.enable = lib.mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = "Whether to install desktop entries for all configured apps.";
    };

    desktopEntries.libraryIcons = lib.mkOption {
      type = types.bool;
      default = true;
      example = false;
      description = "Whether to use the icons from the Steam library for desktop entries.";
    };

    notifications = lib.mkOption {
      type = types.bool;
      default = true;
      example = false;
      description = ''
        Whether to send desktop notifications when winetricks verbs are being installed, or when something goes wrong.
      '';
    };

    apps = lib.mkOption {
      type = mkApps "steam";
      default = { };
      description = ''
        Steam apps to configure, by app ID. Any other name can be used when `id` is set.
      '';
    };

    nonSteamApps = lib.mkOption {
      type = mkApps "non-steam";
      default = { };
      description = ''
        Non-Steam apps to add to the Steam library. Renaming one adds it as a new app, unless `seed` is set.
      '';
    };

    notifySend = lib.mkOption {
      type = types.nullOr types.str;
      default = if cfg.notifications then lib.getExe' pkgs.libnotify "notify-send" else null;
      readOnly = true;
      internal = true;
      visible = false;
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      assertions =
        import ../lib/assertions.nix { inherit lib enabledApps enabledNonSteamApps; }
        ++ lib.concatMap (app: app.assertions) allApps;
      warnings = lib.concatMap (app: app.warnings) allApps;
    })
  ];
}
