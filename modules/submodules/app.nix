{
  lib,
  pkgs,
}:
{
  name,
  config,
  options,
  kind,
  steamConfig,
  ...
}:
let
  inherit (lib) types;
  isSteam = kind == "steam";
  envLib = import ../../lib/env.nix { inherit lib; };
  inherit (import ../../lib/shortcut-id.nix { inherit lib; })
    slugify
    appIdMin
    appIdMax
    seedToId
    mkShortcutGameId
    ;

  displayName = if config.name == name then name else "${config.name} (${name})";
  nameSlug = slugify name;
  slugPattern = "[a-z0-9]+(-[a-z0-9]+)*";
  nameTargetSlug = slugify config.name;
  slugFromName = options.slug.highestPrio == (lib.mkOptionDefault null).priority;
  libraryIconName = "steam-config-nix-${config.appKey}";
  # a store path string stays a string, as getExe takes only a derivation
  drv = types.addCheck types.package lib.isDerivation;
  appPath = "programs.steam-config.${if isSteam then "apps" else "nonSteamApps"}.${name}";

  # steam ignores its own setting for a shortcut
  dropSteamOverlay = !isSteam && config.overlay == false;

  hasOptions =
    dropSteamOverlay
    || config.env != { }
    || config.wrappers != [ ]
    || config.args != [ ]
    || config.preHook != ""
    || config.dllOverrides != { }
    || config.rawLaunchOptions != null
    || config.winetricks != [ ]
    || config.prefixPath != null
    || config.systemd.enable
    || config.filesSpec != null;

  scopeProperties = {
    Description = displayName;
    Wants = config.systemd.target.unitName;
    After = config.systemd.target.unitName;
  }
  // config.systemd.scope.properties;

  renderProperty =
    value: if lib.isBool value then (if value then "yes" else "no") else toString value;

  launchSpec = {
    version = 1;
    key = config.appKey;
    attrName = name;
    appId = config.id;
    kind = if isSteam then "steam" else "nonSteam";
    name = displayName;
    inherit (steamConfig) notifySend;
    env = envLib.toSpec config.env;
    inherit (config)
      dllOverrides
      rawLaunchOptions
      args
      wrappers
      ;
    prefixPath = if config.prefixPath == null then null else toString config.prefixPath;
    winetricks =
      if config.winetricks == [ ] then
        null
      else
        {
          verbs = config.winetricks;
          protontricks = lib.getExe' pkgs.protontricks "protontricks";
          # protontricks finds the prefix by app id under the library, so the relocated one is bound over it
          bwrap = if config.prefixPath != null then lib.getExe' pkgs.bubblewrap "bwrap" else null;
        };
    preHook = if config.preHook == "" then null else config.preHook;
    shell = if config.preHook == "" then null else lib.getExe pkgs.bash;
    envProgram =
      if config.wrappers == [ ] && config.preHook == "" then null else lib.getExe' pkgs.coreutils "env";
    scope =
      if config.systemd.enable then
        {
          systemdRun = lib.getExe' pkgs.systemd "systemd-run";
          systemctl = lib.getExe' pkgs.systemd "systemctl";
          properties = lib.mapAttrs (_: renderProperty) scopeProperties;
        }
      else
        null;
    files = if config.filesSpec == null then null else "${config.filesSpec}";
    inherit dropSteamOverlay;
  };
in
{
  imports = lib.optionals (!isSteam) [
    (lib.mkRemovedOptionModule [ "isHidden" ] "Steam ignores a shortcut's hidden flag.")
    (lib.mkRemovedOptionModule [ "hidden" ] "Steam ignores a shortcut's hidden flag.")
    (lib.mkRenamedOptionModule [ "allowOverlay" ] [ "overlay" ])
  ];

  options = {
    enable = lib.mkOption {
      type = types.bool;
      default = true;
      description = "Whether to apply this app's configuration.";
    };

    name = lib.mkOption {
      type = types.str;
      default = name;
      defaultText = lib.literalMD "the attribute name";
      description = "Display name of this app. For a non-Steam app, this is also its name in the Steam library.";
    };

    compatTool = lib.mkOption {
      type = with types; nullOr (either str package);
      default = null;
      example = "proton_experimental";
      description = ''
        Compatibility tool to run this app with, as in Properties > Compatibility. Either the internal name of an installed tool or a package containing one.
      '';
    };

    overlay = lib.mkOption {
      type = with types; nullOr bool;
      default = null;
      example = false;
      description = "Whether to enable the Steam Overlay for this app. If `null`, the setting in Steam isn't changed.";
    };

    artwork = lib.mkOption {
      type = types.submodule {
        options =
          lib.genAttrs
            (
              [
                "cover"
                "header"
                "hero"
                "logo"
              ]
              ++ lib.optional (!isSteam) "icon"
            )
            (
              slot:
              lib.mkOption {
                type = types.nullOr types.path;
                default = null;
                description =
                  if slot == "icon" then
                    "Icon for this app in the Steam library and its desktop entry."
                  else
                    "Custom ${slot} image for the Steam library.";
              }
            );
      };
      default = { };
      description = "Custom library artwork. This can overwrite images you've set in Steam.";
    };

    env = lib.mkOption {
      inherit (envLib) type;
      default = { };
      example = lib.literalExpression ''
        {
          DXVK_HUD = "fps,gpuload";
          PROTON_ENABLE_WAYLAND = 1;
          TZ = null;
        }
      '';
      description = "Environment variables to set for this app. Variables set to `null` are unset.";
    };

    wrappers = lib.mkOption {
      type = types.listOf (types.coercedTo drv lib.getExe types.str);
      default = [ ];
      example = lib.literalExpression ''
        [
          (lib.getExe pkgs.gamescope)
          "-f"
          "--"
          (lib.getExe' pkgs.mangohud "mangohud")
        ]
      '';
      description = "Commands to wrap this app with, outermost first. Flags go after their command as separate elements.";
    };

    args = lib.mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "-novid"
        "--launcher-skip"
      ];
      description = "Arguments to add to the end of this app's command.";
    };

    preHook = lib.mkOption {
      type = types.lines;
      default = "";
      description = ''
        Bash code to run before this app is launched. These variables can be read and changed:

        - `cmdline`: the command from Steam, as a string
        - `wrappers` and `args`: the values of the options with those names, as arrays

        The app isn't launched if the code exits early.
      '';
    };

    dllOverrides = lib.mkOption {
      type = types.attrsOf (
        types.enum [
          "n"
          "b"
          "n,b"
          "b,n"
          "disabled"
        ]
      );
      default = { };
      example = {
        winhttp = "n,b";
      };
      description = "Wine DLL overrides for this app, set as `WINEDLLOVERRIDES`.";
    };

    rawLaunchOptions = lib.mkOption {
      type = with types; nullOr str;
      default = null;
      example = "gamemoderun %command% -novid";
      description = ''
        Launch options as you would type them in Steam. Without `%command%` they are added as arguments.
      '';
    };

    winetricks = lib.mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "vcrun2022" ];
      description = "Winetricks verbs to install in this app's Proton prefix. They are installed when the app is launched, or on the second launch if it has no prefix yet.";
    };

    prefixPath = lib.mkOption {
      type = with types; nullOr path;
      default = null;
      example = "/mnt/games/prefixes/438100";
      description = "Directory to keep this app's Proton prefix in, instead of Steam's default. The parent directory must exist.";
    };

    systemd = {
      enable = lib.mkOption {
        type = types.bool;
        default = false;
        example = true;
        description = ''
          Whether to run this app in its own systemd scope. The target in `systemd.target.unitName` is active while the app runs, and can be used to start other units with it.
        '';
      };

      target.name = lib.mkOption {
        type = types.strMatching slugPattern;
        default =
          if nameTargetSlug != "" then
            nameTargetSlug
          else if config.appKey != "" then
            config.appKey
          else
            toString config.id;
        defaultText = lib.literalMD "the app's `name`, lowercased with `-` for anything outside `a-z0-9`, or its ID or `slug` when nothing is left";
        description = "Name of this app's systemd target, as in `steam-app-<name>.target`.";
      };

      target.unitName = lib.mkOption {
        type = types.str;
        default = "steam-app-${config.systemd.target.name}.target";
        readOnly = true;
        description = "Full unit name of this app's systemd target.";
      };

      target.unitConfig = lib.mkOption {
        type = types.attrsOf (
          types.oneOf [
            types.str
            types.int
            types.bool
            (types.listOf types.str)
          ]
        );
        default = { };
        description = ''
          Extra settings for the `[Unit]` section of this app's systemd target.
        '';
      };

      scope.properties = lib.mkOption {
        type = types.attrsOf (
          types.oneOf [
            types.str
            types.int
            types.bool
          ]
        );
        default = { };
        example = {
          Slice = "games.slice";
          CPUWeight = 150;
        };
        description = ''
          Extra properties for this app's systemd scope, such as resource limits. `OnFailure` has no effect.
        '';
      };
    };

    desktopEntry = {
      enable = lib.mkOption {
        type = types.bool;
        default = steamConfig.desktopEntries.enable;
        defaultText = lib.literalMD "`programs.steam-config.desktopEntries.enable`";
        description = "Whether to install a desktop entry for this app.";
      };
      name = lib.mkOption {
        type = types.str;
        default = config.name;
        defaultText = lib.literalMD "the app's `name`";
        description = "Name shown in application menus.";
      };
      genericName = lib.mkOption {
        type = with types; nullOr str;
        default = null;
        description = "Generic name shown next to the name in some menus.";
      };
      comment = lib.mkOption {
        type = with types; nullOr str;
        default = null;
        description = "Tooltip text.";
      };
      icon = lib.mkOption {
        type = with types; nullOr (either str path);
        default =
          if isSteam then
            (if config.desktopEntry.useLibraryIcon then libraryIconName else null)
          else
            config.artwork.icon;
        defaultText = lib.literalMD "the app's library icon when `useLibraryIcon` is set, a non-Steam app's `artwork.icon`, otherwise none";
        description = "Icon name or image path.";
      };
      categories = lib.mkOption {
        type = types.listOf types.str;
        default = [ "Game" ];
        description = "Desktop entry categories.";
      };
    }
    // lib.optionalAttrs isSteam {
      useLibraryIcon = lib.mkOption {
        type = types.bool;
        default = steamConfig.desktopEntries.libraryIcons;
        defaultText = lib.literalMD "`programs.steam-config.desktopEntries.libraryIcons`";
        description = "Whether to use this app's icon from the Steam library. If Steam hasn't downloaded it yet, the Steam icon is used until a later rebuild.";
      };
    };

    appKey = lib.mkOption {
      type = types.str;
      default =
        if isSteam then
          toString config.id
        else if slugFromName && nameSlug == "" then
          ""
        else
          config.slug;
      readOnly = true;
      internal = true;
      visible = false;
    };

    launchSpec = lib.mkOption {
      type = types.nullOr types.attrs;
      default = if hasOptions then launchSpec else null;
      readOnly = true;
      internal = true;
      visible = false;
    };

    steamRunId = lib.mkOption {
      type = types.str;
      default = if isSteam then toString config.id else mkShortcutGameId config.id;
      readOnly = true;
      internal = true;
      visible = false;
    };

    warnings = lib.mkOption {
      type = types.listOf types.str;
      default = [ ];
      internal = true;
      visible = false;
    };

    assertions = lib.mkOption {
      type = types.listOf types.attrs;
      default = [ ];
      internal = true;
      visible = false;
    };
  }
  // lib.optionalAttrs isSteam {
    id = lib.mkOption {
      type = types.ints.positive;
      default =
        if lib.match "[0-9]+" name != null then
          lib.toInt name
        else
          throw "programs.steam-config.apps.${name}: `id` must be set, since the attribute name is not an app ID";
      defaultText = lib.literalMD "the attribute name, when it is an app ID";
      example = 438100;
      description = "App ID of this app, from the URL of its store page.";
    };

    betaBranch = lib.mkOption {
      type = with types; nullOr str;
      default = null;
      example = "beta";
      description = "Beta branch to use, as in Properties > Betas. Set to `\"public\"` to opt out of betas.";
    };

    language = lib.mkOption {
      type = with types; nullOr str;
      default = null;
      example = "german";
      description = ''
        Language for this app, as a Steam API language code such as `"english"`, `"german"` or `"schinese"`.
      '';
    };

    updateBehavior = lib.mkOption {
      type =
        with types;
        nullOr (enum [
          "default"
          "onLaunch"
          "highPriority"
        ]);
      default = null;
      example = "onLaunch";
      description = ''
        When Steam downloads updates for this app, as in Properties > Updates.

        - `"default"`: Steam's own choice, "Always keep this game updated"
        - `"onLaunch"`: "Only update this game when I launch it"
        - `"highPriority"`: "High priority", updated before other games
      '';
    };

    allowDownloadsWhileRunning = lib.mkOption {
      type =
        with types;
        nullOr (enum [
          "default"
          "always"
          "never"
        ]);
      default = null;
      example = "always";
      description = "Whether to allow other downloads while this app runs, as in Properties > Updates.";
    };

    steamInput = lib.mkOption {
      type =
        with types;
        nullOr (enum [
          "default"
          "enable"
        ]);
      default = null;
      example = "enable";
      description = "Steam Input setting for this app, as in Properties > Controller.";
    };
  }
  // lib.optionalAttrs (!isSteam) {
    slug = lib.mkOption {
      type = types.strMatching slugPattern;
      default = nameSlug;
      defaultText = lib.literalMD "the attribute name in lowercase, with `-` between words";
      example = "vintage-story";
      description = "Name to use for this app's data directory and desktop entry file. The old data directory isn't moved when this is changed.";
    };

    target = lib.mkOption {
      type = with types; coercedTo drv lib.getExe (either path str);
      example = lib.literalExpression "pkgs.vintagestory";
      description = "Executable for Steam to launch, as a package or an absolute path.";
    };

    startIn = lib.mkOption {
      type = with types; nullOr str;
      default = dirOf (toString config.target);
      defaultText = lib.literalExpression "dirOf target";
      description = "Working directory for this app.";
    };

    inVrLibrary = lib.mkOption {
      type = with types; nullOr bool;
      default = null;
      example = true;
      description = "Whether to show this app in the VR library. If `null`, the setting in Steam isn't changed.";
    };

    seed = lib.mkOption {
      type = types.str;
      default = name;
      defaultText = lib.literalMD "the attribute name";
      example = "vintage-story";
      description = "Seed for this app's ID. A different ID means a new Proton prefix and no play time, so set this and `slug` to their old values when you rename an app.";
    };

    id = lib.mkOption {
      type = types.ints.between appIdMin appIdMax;
      default = seedToId config.seed;
      defaultText = lib.literalMD "an ID generated from `seed`";
      example = 2496815253;
      description = "App ID of this app. Only set this to match an ID that Steam has already assigned.";
    };
  };

  config.assertions =
    map
      (m: {
        assertion = false;
        message = "${appPath}: ${m}";
      })
      (
        lib.optional (
          !isSteam && config.appKey == ""
        ) "`slug` must be set, since the attribute name has no ASCII letter or digit"
        ++ lib.optional (
          config.systemd.enable && config.env ? STEAM_LAUNCH_WRAPPER_SCOPE
        ) "`env.STEAM_LAUNCH_WRAPPER_SCOPE` has no effect with `systemd.enable`"
        ++ lib.optional (
          config.env ? WINEDLLOVERRIDES && config.dllOverrides != { }
        ) "`env.WINEDLLOVERRIDES` and `dllOverrides` cannot both be set"
      );
}
