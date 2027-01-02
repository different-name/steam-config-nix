{
  self,
  nixpkgs,
  home-manager,
  pkgs,
  system,
}:
let
  inherit (nixpkgs) lib;

  art = pkgs.writeText "cover.png" "art";
  merged = pkgs.runCommand "merged" { } ''
    mkdir -p $out/mods
    echo proxy > $out/winhttp.dll
    echo merged > $out/mods/x.txt
  '';

  sample = {
    programs.steam-config = {
      enable = true;
      env.PROTON_ENABLE_WAYLAND = 1;
      defaultCompatTool = "GE-Proton";
      allowDownloadsWhileRunning = false;
      downloadSpeedLimit = 80000;
      desktopUiScale = 1.25;
      desktopEntries.enable = true;
      libraryFolders = [ "/mnt/games" ];
      apps."105600" = {
        overlay = false;
        steamInput = "enable";
        env.SCN = "x";
        args = [
          "-a"
          "two words"
        ];
        systemd.enable = true;
        artwork.cover = art;
        files.game = {
          overlay.".".source = merged;
          overlay."mods/x.txt".text = "hi";
          overlay."bin/tool" = {
            source = art;
            executable = true;
            readOnly = true;
          };
          hide = [ "movies/intro.bik" ];
          passthrough = [ "Saves" ];
          writeDefault."cfg/a.cfg".text = "a";
          writeKeys."Engine.ini" = {
            format = "ini";
            content."Engine.Console".ConsoleKey = "F9";
          };
        };
        files.prefix.writeKeys."user.reg" = {
          format = "unityPrefs";
          content."Software/VRChat/VRChat".VRC_MIRROR_RESOLUTION = 3;
        };
      };
      apps.jellycar = {
        id = 1740930;
        compatTool = "proton_9";
        updateBehavior = "onLaunch";
        allowDownloadsWhileRunning = "never";
        rawLaunchOptions = "MANGOHUD=1 %command% -x";
      };
      nonSteamApps.probe = {
        target = "/opt/probe/run";
        inVrLibrary = true;
        overlay = false;
        env.SCN_APP = "probe";
      };
      nonSteamApps."Vintage Story".target = "/opt/vs/run";
    };
  };

  nixos =
    modules:
    (lib.nixosSystem {
      inherit system;
      modules = [
        self.nixosModules.default
        {
          nixpkgs.config.allowUnfree = true;
          system.stateVersion = "26.05";
          fileSystems."/" = {
            device = "none";
            fsType = "tmpfs";
          };
          boot.loader.grub.enable = false;
          programs.steam.enable = true;
          users.users.alice = {
            isNormalUser = true;
            uid = 1001;
          };
        }
      ]
      ++ modules;
    }).config;
  eval = nixos [ sample ];
  quoted = nixos [
    {
      programs.steam-config = {
        enable = true;
        apps."620" = {
          name = "Portal \"2\" $HOME `id`";
          systemd.enable = true;
          winetricks = [ "corefonts" ];
          preHook = "export Q=1";
        };
      };
    }
  ];
  mergedKeys = nixos [
    {
      programs.steam-config = {
        enable = true;
        apps."620".files.game.writeKeys."a.ini" = {
          format = "ini";
          content.S.a = 1;
        };
        apps."620".wrappers = [ "${art}" ];
        nonSteamApps.script.target = "${art}";
      };
    }
    { programs.steam-config.apps."620".files.game.writeKeys."a.ini".content.S.b = 2; }
  ];
  keepPath = import ../lib/keep-path.nix { inherit lib; };
  vintageEntry = lib.findFirst (
    p: lib.hasInfix "steam-config-nix-vintage-story" (p.name or "")
  ) (throw "no vintage story entry") eval.environment.systemPackages;

  cfg = eval.programs.steam-config;
  stateRule = lib.findFirst (
    r: lib.hasInfix "state.json" r
  ) (throw "no state rule") eval.systemd.tmpfiles.rules;
  stateFile = lib.last (lib.splitString " " stateRule);
  ruleTarget =
    prefix: rules:
    lib.last (
      lib.splitString " " (lib.findFirst (lib.hasPrefix prefix) (throw "no rule ${prefix}") rules)
    );
  launchTree = ruleTarget "L+ /var/lib/steam-config-nix/launch " eval.systemd.tmpfiles.rules;
  quotedLaunchTree = ruleTarget "L+ /var/lib/steam-config-nix/launch " quoted.systemd.tmpfiles.rules;
  launchShellTarget = ruleTarget "L+ /var/lib/steam-config-nix/launch-shell " eval.systemd.tmpfiles.rules;
  spec105600 = "${launchTree}/105600.json";
  specJellycar = "${launchTree}/1740930.json";
  specQuoted = "${quotedLaunchTree}/620.json";
  launch = self.packages.${system}.steam-config-launch;
  jq = lib.getExe pkgs.jq;
  bash = lib.getExe pkgs.bash;
  envRow =
    name: source:
    "  ${name}${lib.concatStrings (lib.genList (_: " ") (51 - lib.stringLength name))}${source}";
  filesSpec105600 = cfg.apps."105600".filesSpec;
  showApp = pkgs.writeText "show-105600" (
    lib.concatLines [
      "105600, app 105600"
      "  spec      @PWD@/xdg/steam-config-nix/launch/105600.json"
      "  global    @PWD@/xdg/steam-config-nix/launch/global.json"
      ""
      "environment, in the order applied"
      (envRow "PROTON_ENABLE_WAYLAND=1" "global")
      (envRow "SCN=x" "env")
      ""
      "scope"
      "  there is no user manager, it launches without a scope"
      ""
      "files"
      "  ${filesSpec105600}"
      "  game      3 overlay, 1 hide, 1 passthrough, 1 writeDefault, 1 writeKeys"
      "  prefix    1 writeKeys"
      ""
      "command line"
      "  %command% -a 'two words'"
      ""
      "exec chain"
      "  ${lib.getExe launch} launch ${filesSpec105600} --"
      "  /bin/sh -c '%command% -a '\\''two words'\\'''"
    ]
  );

  expectedState = {
    onSteamRunning = "wait";
    steam = lib.getExe cfg.launcher;
    notifySend = lib.getExe' pkgs.libnotify "notify-send";
    globalCompatTool = "GE-Proton";
    libraryFolders = [ "/mnt/games" ];
    allowDownloadsWhileRunning = false;
    downloadSpeedLimit = 80000;
    desktopUiScale = 1.25;
    apps = {
      "105600" = {
        overlay = false;
        steamInput = 2;
        libraryIcon = true;
        artwork.cover = "${art}";
        writeDefault.game = [ "cfg/a.cfg" ];
      };
      "1740930" = {
        compatTool = "proton_9";
        updateBehavior = 1;
        backgroundDownloads = 2;
        libraryIcon = true;
      };
    };
    shortcuts."4132570534" = {
      name = "probe";
      exe = "/opt/probe/run";
      dir = "/opt/probe";
      vr = true;
      overlay = false;
    };
    shortcuts."3402148748" = {
      name = "Vintage Story";
      exe = "/opt/vs/run";
      dir = "/opt/vs";
    };
  };
  expectedJson = pkgs.writeText "expected-state.json" (lib.toJSON expectedState);

  layer = cfg.apps."105600".files.game.spec.layer;
  expectedSpec = {
    key = "105600";
    name = "105600";
    appId = 105600;
    bwrap = lib.getExe' pkgs.bubblewrap "bwrap";
    notifySend = lib.getExe' pkgs.libnotify "notify-send";
    locations = {
      game = {
        layer = "${layer}";
        overlay = [
          {
            target = "";
            readOnly = false;
          }
          {
            target = "bin/tool";
            readOnly = true;
          }
          {
            target = "mods/x.txt";
            readOnly = false;
          }
        ];
        hide = [ "movies/intro.bik" ];
        passthrough = [ "Saves" ];
        writeDefault = [
          {
            target = "cfg/a.cfg";
            source = "${pkgs.writeText "steam-config-nix-file" "a"}";
            executable = null;
          }
        ];
        writeKeys = [
          {
            target = "Engine.ini";
            format = "ini";
            content."Engine.Console".ConsoleKey = "F9";
            createIfMissing = false;
          }
        ];
      };
      prefix = {
        layer = null;
        overlay = [ ];
        hide = [ ];
        passthrough = [ ];
        writeDefault = [ ];
        writeKeys = [
          {
            target = "user.reg";
            format = "unityPrefs";
            content."Software/VRChat/VRChat".VRC_MIRROR_RESOLUTION = 3;
            createIfMissing = false;
          }
        ];
      };
    };
  };
  expectedSpecJson = pkgs.writeText "expected-spec.json" (lib.toJSON expectedSpec);

  badFiles = {
    programs.steam-config = {
      enable = true;
      package = pkgs.hello;
      nonSteamApps.probe = {
        target = "/opt/probe/run";
        isHidden = true;
      };
      nonSteamApps.hidden = {
        target = "/opt/h";
        hidden = true;
      };
      nonSteamApps."620".target = "/opt/b";
      nonSteamApps."!!!".target = "/opt/c";
      apps."620".env = {
        STEAM_LAUNCH_WRAPPER_SCOPE = "0";
        WINEDLLOVERRIDES = "winhttp=n,b";
      };
      apps."620".dllOverrides.winhttp = "n,b";
      apps."620".systemd.enable = true;
      apps."620".files.game = {
        overlay."Saves/x.txt".text = "x";
        overlay."a.cfg".text = "a";
        overlay."ro".source = art;
        overlay."ro".readOnly = true;
        overlay."nosource" = { };
        overlay."roottext" = {
          target = ".";
          text = "x";
        };
        overlay."rootro" = {
          target = "./";
          source = art;
          readOnly = true;
        };
        hide = [
          "../escape"
          "Saves/y"
        ];
        passthrough = [ "Saves" ];
        writeDefault."a.cfg".text = "b";
        writeKeys."ro/k.ini" = {
          format = "ini";
          content = { };
        };
        place."z".text = "z";
      };
    };
  };
  hmSteam = pkgs.writeShellScriptBin "steam" "";
  hmUser = {
    home.username = "alice";
    home.homeDirectory = "/home/alice";
    home.stateVersion = "26.05";
    programs.steam-config.steamPackage = hmSteam;
  };
  hm = (import "${home-manager}/lib" { inherit lib; }).homeManagerConfiguration {
    inherit pkgs;
    modules = [
      self.homeModules.default
      sample
      hmUser
      { home.packages = [ hmSteam ]; }
    ];
  };
  hmLayered = (import "${home-manager}/lib" { inherit lib; }).homeManagerConfiguration {
    inherit pkgs;
    modules = [
      self.homeModules.default
      hmUser
      {
        programs.steam-config = {
          enable = true;
          env.FROM_HM = 1;
          apps."105600".env.HM = "y";
          apps."440".overlay = true;
        };
      }
    ];
    extraSpecialArgs.osConfig = eval;
  };
  layeredHome = "${hmLayered.activationPackage}/home-files/.local/share/steam-config-nix";
  hmCfg = hm.config.programs.steam-config;
  hmStateFile = hm.config.home.file.".local/share/steam-config-nix/state.json".source;
  hmExpectedJson = pkgs.writeText "expected-hm-state.json" (
    lib.toJSON (lib.recursiveUpdate expectedState { steam = lib.getExe hmCfg.launcher; })
  );

  # homeManagerConfiguration throws on a failed assertion, so the bad config goes through the module set directly
  hmLib = import "${home-manager}/modules/lib/stdlib-extended.nix" lib;
  badMessages = map (a: a.message) (
    lib.filter (a: !a.assertion)
      (hmLib.evalModules {
        modules = [
          self.homeModules.default
          badFiles
          hmUser
        ]
        ++ import "${home-manager}/modules/modules.nix" {
          inherit pkgs;
          lib = hmLib;
        };
        class = "homeManager";
        specialArgs.modulesPath = "${home-manager}/modules";
      }).config.assertions
  );
  expectMessage =
    needle:
    lib.assertMsg (lib.any (m: lib.hasInfix needle m) badMessages) "missing assertion: ${needle}";
  slugEval =
    apps:
    nixos [
      {
        programs.steam-config = {
          enable = true;
          desktopEntries.enable = true;
          nonSteamApps = apps;
        };
      }
    ];
  failedIn = config: map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
  slugSet = slugEval {
    "!!!" = {
      target = "/opt/c";
      slug = "bang";
      env.SCN = "1";
      files.prefix.overlay."x.cfg".text = "x";
    };
  };
  slugApp = slugSet.programs.steam-config.nonSteamApps."!!!";
  overlayApps =
    (slugEval {
      off = {
        target = "/opt/off";
        overlay = false;
      };
      on = {
        target = "/opt/on";
        overlay = true;
      };
    }).programs.steam-config.nonSteamApps;
  slugDuplicate = slugEval {
    a = {
      target = "/opt/a";
      slug = "same";
    };
    b = {
      target = "/opt/b";
      slug = "same";
    };
  };
  slugSteamClash = nixos [
    {
      programs.steam-config = {
        enable = true;
        apps."620".overlay = false;
        nonSteamApps.x = {
          target = "/opt/x";
          slug = "620";
        };
      };
    }
  ];
  steamIdClash = nixos [
    {
      programs.steam-config = {
        enable = true;
        apps."620".overlay = false;
        apps.portal = {
          id = 620;
          overlay = true;
        };
      };
    }
  ];
  slugRejected =
    slug:
    !(builtins.tryEval
      (slugEval {
        x = {
          target = "/opt/x";
          inherit slug;
        };
      }).programs.steam-config.nonSteamApps.x.slug
    ).success;
  targetEval =
    app:
    nixos [
      {
        programs.steam-config = {
          enable = true;
          apps."620" = app;
        };
      }
    ];
  kanaApps = {
    programs.steam-config = {
      enable = true;
      nonSteamApps."ゲーム" = {
        target = "/opt/k";
        systemd.enable = true;
      };
    };
  };
  kanaMessage = "programs.steam-config.nonSteamApps.ゲーム: `slug` must be set, since the attribute name has no ASCII letter or digit";
  kanaHm = map (a: a.message) (
    lib.filter (a: !a.assertion)
      (hmLib.evalModules {
        modules = [
          self.homeModules.default
          kanaApps
          hmUser
        ]
        ++ import "${home-manager}/modules/modules.nix" {
          inherit pkgs;
          lib = hmLib;
        };
        class = "homeManager";
        specialArgs.modulesPath = "${home-manager}/modules";
      }).config.assertions
  );
  targetOf = app: (targetEval app).programs.steam-config.apps."620".systemd.target;
  targetRejected =
    name:
    !(builtins.tryEval
      (targetOf {
        systemd.enable = true;
        systemd.target.name = name;
      }).name
    ).success;
  envEval =
    env:
    nixos [
      {
        programs.steam-config = {
          enable = true;
          inherit env;
          apps."620".env = env;
        };
      }
    ];
  appEnvRejected =
    env: !(builtins.tryEval (lib.attrNames (envEval env).programs.steam-config.apps."620".env)).success;
  globalEnvRejected =
    env: !(builtins.tryEval (lib.attrNames (envEval env).programs.steam-config.env)).success;
  desktopEval = nixos [
    {
      programs.steam-config = {
        enable = true;
        desktopEntries.enable = true;
        apps.skyrim.id = 489830;
        apps."モンハン".id = 582010;
        nonSteamApps.skyrim.target = "/opt/mo2";
      };
    }
  ];
  desktopNames =
    config:
    lib.sort lib.lessThan (
      lib.filter (lib.hasPrefix "steam-config-nix-") (
        map (p: p.name or "") config.environment.systemPackages
      )
    );
  retired = nixos [
    {
      programs.steam-config = {
        enable = true;
        apps."620".files.game = {
          remove = [ "movies/intro.bik" ];
          patch."a.ini" = {
            format = "ini";
            content.S.k = 1;
          };
        };
        nonSteamApps.vs = {
          target = "/opt/vs";
          allowOverlay = false;
        };
      };
    }
  ];
  retiredCfg = retired.programs.steam-config;
  retiredWarned = needle: lib.any (lib.hasInfix needle) retired.warnings;
  oldNamespace = nixos [ { programs.steam.config.enable = true; } ];
  oldNamespaceLine = "Use `programs.steam-config` instead, see https://different-name.github.io/steam-config-nix/docs/upgrade-0.7/";
  patcherUnit = eval.systemd.user.services.steam-config-patcher;
  userActivation = pkgs.writeText "user-activation" eval.system.userActivationScripts.script;

  docsSnippets =
    let
      pages = lib.filter (lib.hasSuffix ".md") (lib.filesystem.listFilesRecursive ../docs/content);
      blocksIn =
        page:
        let
          # a bare fence excludes the {eval=false} blocks
          after = lib.drop 1 (lib.splitString "```nix\n" (lib.readFile page));
          relative = lib.removePrefix "${toString ../docs/content}/" (toString page);
        in
        lib.imap0 (index: chunk: {
          name = "${lib.replaceStrings [ "/" ] [ "-" ] relative}-${toString index}";
          source = "${relative}:${toString index}";
          text = lib.head (lib.splitString "\n```" chunk);
        }) after;
    in
    lib.concatMap blocksIn pages;

  # a snippet reaches the store on its own, so a page relative path needs a stand in
  withAssets =
    text:
    lib.concatMapStrings (part: if lib.isList part then "snippetAsset" else part) (
      builtins.split "\\./[A-Za-z0-9_.-]+" text
    );

  evalSnippet =
    block:
    let
      module = import (
        builtins.toFile "${block.name}.nix" ''
          { lib, pkgs, config, ... }:
          let snippetAsset = pkgs.emptyFile; in
          {
          ${withAssets block.text}
          }
        ''
      );
      snippet = nixos [
        { programs.steam-config.enable = true; }
        # without _file a failing snippet reports <unknown-file> instead of its page
        {
          _file = block.source;
          imports = [ module ];
        }
      ];
      failed = map (a: a.message) (lib.filter (a: !a.assertion) snippet.assertions);
      forced = lib.toJSON {
        rules = snippet.systemd.tmpfiles.rules;
        entries = map (p: p.drvPath) snippet.environment.systemPackages;
      };
      # forcing our own tree never reaches an option a snippet sets elsewhere, so walk what it defines
      defined =
        let
          applied = module {
            inherit lib pkgs;
            config = snippet;
          };
        in
        removeAttrs (applied.config or applied) [
          "imports"
          "options"
          "_file"
          "key"
        ];
      # an option that does not exist throws while the attribute below it is looked up
      leaves =
        path: value:
        if lib.isAttrs value && !lib.isDerivation value && (value._type or null) == null then
          lib.concatMap (name: leaves (path ++ [ name ]) value.${name}) (lib.attrNames value)
        else
          [ (lib.seq (lib.attrByPath path null snippet) true) ];
    in
    assert lib.assertMsg (failed == [ ]) "${block.source}: ${lib.concatStringsSep "\n" failed}";
    lib.seq forced (lib.deepSeq (leaves [ ] defined) block.source);
in
{
  module-eval = pkgs.runCommand "module-eval" { } (
    assert lib.assertMsg (
      cfg.nonSteamApps.probe.id == 4132570534
      && cfg.nonSteamApps.probe.steamRunId == "17749255291976810496"
    ) "the shortcut id and run id follow the seed";
    assert lib.assertMsg (
      patcherUnit.serviceConfig.Type == "exec"
    ) "the patcher unit exits after a run so the next start runs it again";
    assert lib.assertMsg (
      cfg.nonSteamApps."Vintage Story".id == 3402148748
    ) "the seed is the attribute name";
    assert lib.assertMsg (
      eval.systemd.user.targets ? "steam-app-105600"
    ) "an app with systemd.enable gets a target";
    assert lib.assertMsg (
      mergedKeys.programs.steam-config.apps."620".files.game.writeKeys."a.ini".content == {
        S = {
          a = 1;
          b = 2;
        };
      }
    ) "writeKeys content merges across definitions";
    assert lib.assertMsg (
      let
        kept = keepPath ./default.nix;
      in
      lib.hasContext kept && lib.hasSuffix "-default.nix" kept
    ) "a path inside the store keeps a reference";
    assert lib.assertMsg (keepPath "/mnt/games" == "/mnt/games") "a string path is left alone";
    assert lib.assertMsg (
      mergedKeys.programs.steam-config.apps."620".wrappers == [ "${art}" ]
      && mergedKeys.programs.steam-config.nonSteamApps.script.target == "${art}"
      && lib.hasContext (lib.head mergedKeys.programs.steam-config.apps."620".wrappers)
    ) "a store path string is kept as given";
    assert lib.assertMsg (
      !(eval.systemd.user.targets ? "steam-app-jellycar")
    ) "an app without systemd.enable gets no target";
    assert lib.assertMsg (
      quoted.programs.steam-config.apps."620".launchSpec.name == "Portal \"2\" $HOME `id` (620)"
    ) "the display name reaches the launch spec verbatim";
    assert lib.assertMsg (
      overlayApps.off.launchSpec.dropSteamOverlay && overlayApps.on.launchSpec == null
    ) "a non-Steam app with nothing but the overlay off gets a launch spec";
    assert lib.assertMsg (
      launchShellTarget == lib.getExe launch
    ) "the launch shell links the launch package";
    assert lib.assertMsg (lib.all (r: lib.elem r eval.systemd.tmpfiles.rules) [
      "r /var/lib/steam-config-nix/apps"
      "r /var/lib/steam-config-nix/launch-env.sh"
    ]) "the old dispatch link and launch env are cleaned up";
    assert lib.assertMsg (
      !(eval.system.activationScripts ? steam-config-nix-launch-shell)
    ) "the launch shell is a link, nothing is installed on activation";
    ''
      ${lib.getExe pkgs.jq} -S . ${stateFile} > actual.json
      ${lib.getExe pkgs.jq} -S . ${expectedJson} > expected.json
      diff expected.json actual.json
      ${lib.getExe pkgs.jq} -S . ${cfg.apps."105600".filesSpec} > actual-spec.json
      ${lib.getExe pkgs.jq} -S . ${expectedSpecJson} > expected-spec.json
      diff expected-spec.json actual-spec.json
      test "$(cat ${layer}/mods/x.txt)" = hi
      test "$(cat ${layer}/winhttp.dll)" = proxy
      test -x ${layer}/bin/tool
      test ! -e ${layer}/movies
      test ! -e ${layer}/cfg
      grep -q 'steam://rungameid/14612117608820899840' ${vintageEntry}/share/applications/*.desktop
      ${jq} -e '.name == "Portal \"2\" $HOME `id` (620)"' ${specQuoted}
      grep -q 'STEAM_GAME_LAUNCH_SHELL=/var/lib/steam-config-nix/launch-shell' ${cfg.launcher}/bin/steam
      ${jq} -e '.env.SCN_APP == "probe" and .kind == "nonSteam"' ${launchTree}/4132570534.json
      ${jq} -e '.env.PROTON_ENABLE_WAYLAND == "1"' ${launchTree}/global.json
      test ! -e ${launchTree}/3402148748.json
      grep -q '/var/lib/steam-config-nix/state.json' ${patcherUnit.serviceConfig.ExecStart}
      grep -q 'local/share}/steam-config-nix"/state.json /var/lib' ${patcherUnit.serviceConfig.ExecStart}
      grep -q steam-config-patcher.service ${userActivation}
      touch $out
    ''
  );

  launch-shell = pkgs.runCommand "launch-shell" { } ''
    export HOME=$PWD
    data=$PWD/xdg/steam-config-nix
    mkdir -p $data
    touch $data/state.json
    ln -s ${launchShellTarget} $data/launch-shell
    ln -s ${launchTree} $data/launch
    export XDG_DATA_HOME=$PWD/xdg
    shell=$data/launch-shell
    expect() {
      test "$1" = "$2" || { echo "expected: $2, got: $1"; exit 1; }
    }

    export SteamAppId=105600
    expect "$($shell "printf '[%s]' x" 2>err)" "[x][-a][two words]"
    grep -q 'game was not found, skipping its files' err
    grep -q 'no systemd user manager is reachable' err
    expect "$($shell -c "printf '[%s]' x" 2>/dev/null)" "[x][-a][two words]"

    export SteamAppId=1740930
    expect "$($shell "printf '[%s]' x")" "[x][-x]"
    expect "$($shell "sh -c 'printf %s \"\$MANGOHUD\"'")" 1

    export SteamAppId=440
    expect "$($shell 'echo "$PROTON_ENABLE_WAYLAND"')" 1
    expect "$($shell 'echo game' extra)" game

    export SteamAppId=4132570534
    expect "$($shell 'echo "$SCN_APP"')" probe

    steam=/s/ubuntu12_32/gameoverlayrenderer.so:/s/ubuntu12_64/gameoverlayrenderer.so
    overlay() {
      LD_PRELOAD=$1 ENABLE_VK_LAYER_VALVE_steam_overlay_1=1 $shell \
        'printf "%s|%s\n" "''${LD_PRELOAD-unset}" "''${ENABLE_VK_LAYER_VALVE_steam_overlay_1-unset}" #' 2>/dev/null
    }
    expect "$(overlay $steam)" "unset|unset"
    expect "$(overlay $steam:/g/other.so)" "/g/other.so|unset"
    export SteamAppId=105600
    expect "$(overlay $steam)" "$steam|1"

    alt=$PWD/alt/steam-config-nix
    mkdir -p $alt/launch $PWD/prefixes
    touch $alt/state.json
    ln -s ${launchShellTarget} $alt/launch-shell
    export XDG_DATA_HOME=$PWD/alt
    shell=$alt/launch-shell
    spec() {
      ${jq} -n --argjson id "$1" "{version: 1, key: \"t\", appId: \$id, kind: \"steam\", name: \"t\", notifySend: null, env: {}, dllOverrides: {}, args: [], wrappers: []} + $2" > $alt/launch/$1.json
    }

    export SteamAppId=440
    echo garbage > $alt/launch/global.json
    expect "$($shell 'echo game' 2>err)" game
    grep -q global.json err
    rm $alt/launch/global.json
    expect "$($shell 'echo game')" game

    export SteamAppId=7
    echo '{"version": 2}' > $alt/launch/7.json
    expect "$($shell 'echo game' 2>err)" game
    grep -q 7.json err

    spec 7 '{prefixPath: "'$PWD'/missing/7"}'
    if $shell 'touch ran' 2>err; then exit 1; else expect $? 1; fi
    test ! -e ran
    grep -q 't was not launched, prefixPath parent ' err
    spec 7 '{prefixPath: "'$PWD'/prefixes/7"}'
    expect "$($shell 'echo "$STEAM_COMPAT_DATA_PATH"')" $PWD/prefixes/7
    test -d prefixes/7


    spec 7 '{wrappers: ["A=1", "sh", "-c", "exec \"$@\"", "w"], envProgram: "${lib.getExe' pkgs.coreutils "env"}"}'
    expect "$($shell 'echo "$A"')" 1

    spec 7 '{preHook: "export HOOK=1\ncmdline=\"printf %s- edited $HOOK\"\nargs+=(\"two words\")", shell: "${bash}", args: ["-a"]}'
    expect "$($shell 'printf x')" "edited-1--a-two words-"

    spec 7 '{dropSteamOverlay: true, preHook: "cmdline=\"printf %s ''${LD_PRELOAD-unset}\"", shell: "${bash}"}'
    expect "$(LD_PRELOAD=$steam $shell x 2>/dev/null)" unset

    spec 7 '{env: {DROP: null, KEEP: "k"}, dllOverrides: {d3d9: "disabled", winhttp: "n,b"}}'
    expect "$(DROP=1 WINEDLLOVERRIDES=old $shell 'echo "''${DROP-unset} $KEEP $WINEDLLOVERRIDES"')" "unset k d3d9=;winhttp=n,b"

    spec 7 '{scope: {systemdRun: "/nonexistent", systemctl: "${lib.getExe' pkgs.coreutils "false"}", properties: {}}}'
    expect "$(STEAM_LAUNCH_WRAPPER_SCOPE=1 $shell 'echo "$STEAM_LAUNCH_WRAPPER_SCOPE"' 2>err)" 1
    grep -q 'no systemd user manager is reachable, launching t without a scope' err

    printf '#!%s\necho "$*" >> %s/pt.log\nexit "''${PT_EXIT:-0}"\n' ${bash} "$PWD" > pt
    chmod +x pt
    spec 7 '{winetricks: {verbs: ["a", "b"], protontricks: "'$PWD'/pt", bwrap: null}}'
    export STEAM_COMPAT_DATA_PATH=$PWD/compat STEAM_COMPAT_APP_ID=7
    expect "$($shell 'echo game')" game
    test ! -e pt.log
    mkdir -p compat/pfx
    PT_EXIT=1 $shell 'echo game' > out 2>err
    expect "$(tail -n1 out)" game
    grep -qx 'steam-config-nix: applying winetricks verbs: a b' out
    grep -q 'winetricks failed (exit status: 1), verbs will run again on the next launch' err
    test ! -e compat/steam-config-nix-winetricks
    $shell 'echo game' > out
    expect "$(tail -n1 out)" game
    expect "$(cat compat/steam-config-nix-winetricks)" "a b"
    expect "$($shell 'echo game')" game
    expect "$(wc -l < pt.log)" 2
    grep -qx '7 -q a b' pt.log
    unset STEAM_COMPAT_DATA_PATH STEAM_COMPAT_APP_ID

    if $shell 2>/dev/null; then exit 1; else expect $? 2; fi

    export XDG_DATA_HOME=$PWD/xdg
    show() { ${lib.getExe launch} show "$@" | sed "s|$PWD|@PWD@|g"; }
    show 105600 | diff ${showApp} -
    if ${lib.getExe launch} show nosuch 2>/dev/null; then exit 1; else expect $? 1; fi

    touch $out
  '';

  launch-spec = pkgs.runCommand "launch-spec" { } ''
    ${jq} -e '.env.SCN == "x" and .args == ["-a", "two words"]' ${spec105600}
    ${jq} -e '.shell == null and .envProgram == null' ${spec105600}
    ${jq} -e '.scope.properties | .Description == "105600" and .Wants == "steam-app-105600.target" and .After == "steam-app-105600.target"' ${spec105600}
    ${jq} -e '.files == "${cfg.apps."105600".filesSpec}"' ${spec105600}
    ${jq} -e '.rawLaunchOptions == "MANGOHUD=1 %command% -x" and .files == null and .scope == null' ${specJellycar}
    ${jq} -e '.winetricks.verbs == ["corefonts"] and .winetricks.bwrap == null' ${specQuoted}
    ${jq} -e '.notifySend | startswith("/nix/store/")' ${specQuoted}
    ${jq} -e '.wrappers == [] and .envProgram == "${lib.getExe' pkgs.coreutils "env"}"' ${specQuoted}
    ${jq} -e '.dropSteamOverlay == false' ${spec105600}
    ${jq} -e '.dropSteamOverlay' ${launchTree}/4132570534.json
    touch $out
  '';

  home-manager = pkgs.runCommand "home-manager" { } (
    assert lib.assertMsg (
      !lib.any (lib.hasInfix "/etc/systemd/user/steam-config-patcher.service") (
        map (e: e.data) (lib.attrValues hm.config.home.activation)
      )
    ) "a standalone Home Manager activation does not look for the NixOS patcher unit";
    assert lib.assertMsg
      (
        let
          step = hm.config.home.activation.steam-config-nix-patcher.data;
        in
        lib.hasInfix "|| true" step && !lib.hasInfix "warnEcho" step
      )
      "a failed patcher start leaves systemctl's own error as the only message and does not stop activation";
    assert lib.assertMsg (
      hm.config.systemd.user.targets ? "steam-app-105600"
    ) "an app with systemd.enable gets a target";
    assert lib.assertMsg (
      hm.config.xdg.desktopEntries ? "steam-config-nix-105600"
    ) "a configured app gets a desktop entry";
    assert lib.assertMsg (
      hm.config.home.activation ? steam-config-nix-patcher
    ) "the activation starts the patcher";
    ''
      grep -q '/home/alice/.local/share/steam-config-nix/state.json' ${toString hm.config.systemd.user.services.steam-config-patcher.Service.ExecStart}
      ${lib.getExe pkgs.jq} -S . ${hmStateFile} > actual.json
      ${lib.getExe pkgs.jq} -S . ${hmExpectedJson} > expected.json
      diff expected.json actual.json
      home=${hm.activationPackage}/home-files
      test -f $home/.local/share/steam-config-nix/state.json
      for id in 105600 1740930 4132570534 global; do
        test -f $home/.local/share/steam-config-nix/launch/$id.json
      done
      test ! -e $home/.local/share/steam-config-nix/apps
      test "$(readlink -f $home/.local/share/steam-config-nix/launch-shell)" = ${lib.getExe launch}
      grep -q 'STEAM_GAME_LAUNCH_SHELL=/home/alice/.local/share/steam-config-nix/launch-shell' ${hm.activationPackage}/home-path/bin/steam
      grep -q 'Icon=steam-config-nix-105600' ${hm.activationPackage}/home-path/share/applications/steam-config-nix-105600.desktop
      touch $out
    ''
  );

  layered = pkgs.runCommand "layered" { } (
    assert lib.assertMsg (
      !(hmLayered.config.home.file ? ".local/share/steam-config-nix/launch-shell")
    ) "the NixOS launch shell serves a layered Home Manager user";
    assert lib.assertMsg (
      !lib.any (lib.hasInfix "programs.steam-config") hmLayered.config.warnings
    ) "a layered Home Manager user gets no warning about the NixOS apps it replaces";
    assert lib.assertMsg (
      !(hmLayered.config.systemd.user.services ? steam-config-patcher)
    ) "the NixOS patcher unit serves a layered Home Manager user";
    assert lib.assertMsg (
      hmLayered.config.home.activation ? steam-config-nix-patcher
    ) "a layered Home Manager user still starts the patcher on activation";
    ''
      ${jq} -e '.apps | has("105600") and has("440") and (has("1740930") | not)' ${layeredHome}/state.json
      ${jq} -e '.shortcuts // {} | has("4132570534") | not' ${layeredHome}/state.json
      ${jq} -e '.env.HM == "y" and (.env | has("SCN") | not)' ${layeredHome}/launch/105600.json
      ${jq} -e '.env.FROM_HM == "1" and (.env | has("PROTON_ENABLE_WAYLAND") | not)' ${layeredHome}/launch/global.json
      grep -q 'STEAM_GAME_LAUNCH_SHELL=/var/lib/steam-config-nix/launch-shell' ${hmLayered.config.programs.steam-config.launcher}/bin/steam
      touch $out
    ''
  );

  inherit launch;
  patcher = self.packages.${system}.steam-config-patcher;
  files-vm = import ./files-vm.nix { inherit self pkgs system; };
  patcher-vm = import ./patcher-vm.nix { inherit self pkgs system; };

  files-assertions = pkgs.runCommand "files-assertions" { } (
    assert expectMessage
      "the overlay target `Saves/x.txt` cannot be inside the passthrough directory `Saves`";
    assert expectMessage "the hidden path `Saves/y` cannot be inside the passthrough directory `Saves`";
    assert expectMessage
      "the path `a.cfg` cannot be used in both `overlay` and `writeDefault` simultaneously";
    assert expectMessage "`../escape` must be inside the game";
    assert expectMessage "the written path `ro/k.ini` cannot be inside the read-only overlay `ro`";
    assert expectMessage "`overlay.nosource` must set exactly one of `source` or `text`";
    assert expectMessage
      "`overlay.\".\"` is the game root, which is a directory, so it cannot use `text`";
    assert expectMessage "`overlay.\"./\"` is the game root, which cannot be `readOnly`";
    assert expectMessage "The option definition `place' in";
    assert expectMessage "`writeDefault` for `\"seed\"`.";
    assert expectMessage "The option definition `isHidden' in";
    assert expectMessage "The option definition `hidden' in";
    assert expectMessage
      "no longer has any effect; please remove it.\nSteam ignores a shortcut's hidden flag.";
    assert expectMessage "`env.STEAM_LAUNCH_WRAPPER_SCOPE` has no effect with `systemd.enable`";
    assert expectMessage "`env.WINEDLLOVERRIDES` and `dllOverrides` cannot both be set";
    assert expectMessage "a non-Steam app's `slug` must be unique and not match a Steam app's ID: 620";
    assert expectMessage
      "programs.steam-config.nonSteamApps.!!!: `slug` must be set, since the attribute name has no ASCII letter or digit";
    assert expectMessage "The option definition `programs.steam-config.package' in";
    assert expectMessage
      "Use `programs.steam-config.packages.patcher` and `programs.steam-config.packages.launch` instead.";
    "touch $out"
  );

  slug = pkgs.runCommand "slug" { } (
    assert cfg.nonSteamApps."Vintage Story".slug == "vintage-story";
    assert cfg.nonSteamApps."Vintage Story".appKey == "vintage-story";
    assert failedIn slugSet == [ ];
    assert slugApp.appKey == "bang";
    assert slugApp.launchSpec.key == "bang";
    assert lib.hasInfix "steam-config-nix-files-bang.json" "${slugApp.filesSpec}";
    assert lib.hasInfix "steam-config-nix-files-bang-prefix" "${slugApp.files.prefix.spec.layer}";
    assert slugApp.id == (import ../lib/shortcut-id.nix { inherit lib; }).seedToId "!!!";
    assert lib.any (
      p: lib.hasInfix "steam-config-nix-bang" (p.name or "")
    ) slugSet.environment.systemPackages;
    assert lib.any (lib.hasInfix "must be unique and not match a Steam app's ID: same") (
      failedIn slugDuplicate
    );
    assert lib.any (lib.hasInfix "must be unique and not match a Steam app's ID: 620") (
      failedIn slugSteamClash
    );
    assert
      failedIn steamIdClash
      == [ "programs.steam-config: app IDs must be unique, set a different `id` or `seed`: 620" ];
    assert slugRejected "Bad Slug";
    assert slugRejected "a--b";
    assert slugRejected "-a";
    assert slugRejected "";
    assert !(slugRejected "a-b2");
    "touch $out"
  );

  retired-options = pkgs.runCommand "retired-options" { } (
    assert failedIn retired == [ ];
    assert retiredCfg.enable;
    assert retiredCfg.nonSteamApps.vs.overlay == false;
    assert retiredCfg.apps."620".files.game.hide == [ "movies/intro.bik" ];
    assert retiredCfg.apps."620".files.game.writeKeys."a.ini".content.S.k == 1;
    assert lib.any (m: lib.hasInfix "`programs.steam.config'" m && lib.hasInfix oldNamespaceLine m) (
      failedIn oldNamespace
    );
    assert retiredWarned "The option `allowOverlay' defined in";
    assert retiredWarned "has been renamed to `overlay'.";
    assert retiredWarned "has been renamed to `hide'.";
    assert retiredWarned "has been renamed to `writeKeys'.";
    "touch $out"
  );

  systemd-target = pkgs.runCommand "systemd-target" { } (
    assert lib.elem kanaMessage (failedIn (nixos [ kanaApps ]));
    assert lib.elem kanaMessage kanaHm;
    assert
      (targetOf {
        name = "Race The Sun";
        systemd.enable = true;
      }).name == "race-the-sun";
    assert
      (targetOf {
        name = "!!!";
        systemd.enable = true;
      }).name == "620";
    assert
      failedIn (targetEval {
        name = "!!!";
        systemd.enable = true;
      }) == [ ];
    assert
      (slugEval {
        "!!!" = {
          target = "/opt/c";
          slug = "bang";
          systemd.enable = true;
        };
      }).programs.steam-config.nonSteamApps."!!!".systemd.target.name == "bang";
    assert
      failedIn (targetEval {
        name = "!!!";
        systemd.enable = true;
        systemd.target.name = "rts";
      }) == [ ];
    assert
      (targetOf {
        name = "!!!";
        systemd.enable = true;
        systemd.target.name = "rts";
      }).unitName == "steam-app-rts.target";
    assert targetRejected "Bad Name";
    assert targetRejected "a_b";
    assert targetRejected "";
    assert targetRejected "a--b";
    assert targetRejected "-a";
    assert !(targetRejected "a-b2");
    "touch $out"
  );

  env-names = pkgs.runCommand "env-names" { } (
    assert appEnvRejected { "A=B" = "1"; };
    assert globalEnvRejected { "A=B" = "1"; };
    assert appEnvRejected { "" = "1"; };
    assert globalEnvRejected { "" = "1"; };
    assert !(appEnvRejected { DXVK_HUD = "fps"; });
    assert !(globalEnvRejected { TZ = null; });
    "touch $out"
  );

  desktop-entries = pkgs.runCommand "desktop-entries" { } (
    assert lib.assertMsg (failedIn desktopEval == [ ]) "no assertion for distinct keys";
    assert lib.assertMsg (
      desktopNames desktopEval == [
        "steam-config-nix-489830.desktop"
        "steam-config-nix-582010.desktop"
        "steam-config-nix-skyrim.desktop"
      ]
    ) "desktop entries are named by key: ${toString (desktopNames desktopEval)}";
    assert lib.any (lib.hasInfix "must be unique and not match a Steam app's ID: 620") (
      failedIn slugSteamClash
    );
    "touch $out"
  );

  docs-snippets = pkgs.runCommand "docs-snippets" { } ''
    echo "evaluated ${toString (lib.length docsSnippets)} doc snippets:"
    ${lib.concatMapStringsSep "\n" (b: "echo '  ${evalSnippet b}'") docsSnippets}
    touch $out
  '';

  docs-options = pkgs.runCommand "docs-options" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 ${./docs-options.py} ${
      import ../docs/options.nix {
        inherit lib pkgs;
        inherit (pkgs) nixosOptionsDoc;
        inherit (self) homeModules;
      }
    } ${../docs/content}
    touch $out
  '';

  formatting = pkgs.runCommand "formatting" { nativeBuildInputs = [ self.formatter.${system} ]; } ''
    cp -r ${self} src
    chmod -R u+w src
    cd src
    treefmt --ci --no-cache --tree-root "$PWD"
    touch $out
  '';
}
