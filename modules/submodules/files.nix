{
  lib,
  pkgs,
}:
{
  name,
  config,
  kind,
  steamConfig,
  ...
}:
let
  inherit (lib) types;
  isSteam = kind == "steam";
  appPath = "programs.steam-config.${if isSteam then "apps" else "nonSteamApps"}.${name}";
  appKey = config.appKey;

  normalise =
    p: lib.concatStringsSep "/" (lib.filter (part: part != "" && part != ".") (lib.splitString "/" p));
  outside = p: lib.hasPrefix "/" p || lib.elem ".." (lib.splitString "/" p);
  unsafe = p: outside p || normalise p == "";
  within = path: dir: path == dir || lib.hasPrefix "${dir}/" path;

  resolveSource =
    entry:
    if entry.text != null then pkgs.writeText "steam-config-nix-file" entry.text else entry.source;

  rootOf = {
    game = "the app's install directory";
    prefix = "the `pfx` directory of the app's Proton prefix";
  };

  overlayEntry =
    loc:
    types.submodule (
      { name, ... }: {
        options = {
          enable = lib.mkOption {
            type = types.bool;
            default = true;
            description = "Whether to apply this entry.";
          };
          source = lib.mkOption {
            type = types.nullOr types.path;
            default = null;
            example = lib.literalExpression "./mods/plugin.dll";
            description = "Path of the source file or directory. Either `source` or `text` must be set.";
          };
          text = lib.mkOption {
            type = types.nullOr types.lines;
            default = null;
            description = "Text of the file. Either `source` or `text` must be set.";
          };
          target = lib.mkOption {
            type = types.str;
            default = name;
            defaultText = lib.literalMD "the attribute name";
            example = "BepInEx/plugins/plugin.dll";
            description = "Path of the file or directory, relative to ${rootOf.${loc}}. Use `.` to merge a directory into it.";
          };
          executable = lib.mkOption {
            type = types.nullOr types.bool;
            default = null;
            example = true;
            description = "Whether to make the file executable. If `null`, the source file's own permission is kept. For a directory, this applies to all files in it.";
          };
          readOnly = lib.mkOption {
            type = types.bool;
            default = false;
            example = true;
            description = "Whether to stop the app from changing or replacing the file. This is useful for files that the app overwrites when it starts.";
          };
        };
      }
    );

  writeDefaultEntry =
    loc:
    types.submodule (
      { name, ... }: {
        options = {
          enable = lib.mkOption {
            type = types.bool;
            default = true;
            description = "Whether to apply this entry.";
          };
          source = lib.mkOption {
            type = types.nullOr types.path;
            default = null;
            example = lib.literalExpression "./MoreCompany.cfg";
            description = "Path of the source file or directory. Either `source` or `text` must be set.";
          };
          text = lib.mkOption {
            type = types.nullOr types.lines;
            default = null;
            description = "Text of the file. Either `source` or `text` must be set.";
          };
          target = lib.mkOption {
            type = types.str;
            default = name;
            defaultText = lib.literalMD "the attribute name";
            example = "BepInEx/config/MoreCompany.cfg";
            description = "Path of the file or directory, relative to ${rootOf.${loc}}.";
          };
          executable = lib.mkOption {
            type = types.nullOr types.bool;
            default = null;
            example = true;
            description = "Whether to make the file executable. If `null`, the source file's own permission is kept. For a directory, this applies to all files in it.";
          };
        };
      }
    );

  writeKeysEntry =
    loc:
    types.submodule (
      { name, ... }: {
        options = {
          enable = lib.mkOption {
            type = types.bool;
            default = true;
            description = "Whether to apply this entry.";
          };
          target = lib.mkOption {
            type = types.str;
            default = name;
            defaultText = lib.literalMD "the attribute name";
            example = "Engine/Config/BaseEngine.ini";
            description = "Path of the file, relative to ${rootOf.${loc}}.";
          };
          format = lib.mkOption {
            type = types.enum [
              "ini"
              "json"
              "sjson"
              "registry"
              "unityPrefs"
              "keyvalue"
              "sourceConvars"
            ];
            example = "ini";
            description = ''
              Format of the file.

              - `"ini"`: INI file, `content` is an attribute set of sections. Use a list for a key that appears more than once, as in Unreal Engine.
              - `"json"`: JSON file
              - `"sjson"`: Simplified JSON file, used by Stingray games
              - `"keyvalue"`: Valve KeyValues (VDF) file, comments are removed
              - `"sourceConvars"`: Source engine config such as `autoexec.cfg`, `content` is an attribute set of convars
              - `"registry"`: Wine registry file such as `user.reg`, `content` is an attribute set of key paths
              - `"unityPrefs"`: Unity PlayerPrefs in `user.reg`, `content` is an attribute set of `Software/<Company>/<Product>` paths. Use the key names without the `_h` and number that Unity adds.
            '';
          };
          content = lib.mkOption {
            type = types.attrsOf types.anything;
            example = lib.literalExpression ''{ "Engine.Console".ConsoleKey = "F9"; }'';
            description = "Keys to set in the file. The structure depends on `format`.";
          };
          createIfMissing = lib.mkOption {
            type = types.bool;
            default = false;
            example = true;
            description = "Whether to create the file if it doesn't exist. If `false`, the keys are set once the app has created it.";
          };
        };
      }
    );

  location =
    loc:
    types.submodule (
      { config, ... }:
      let
        locPath = "${appPath}.files.${loc}";
        entries = family: lib.filter (e: e.enable) (lib.attrValues config.${family});
        overlayTargets = map (e: normalise e.target) (entries "overlay");
        hideTargets = map normalise config.hide;
        passthroughDirs = map normalise config.passthrough;
        writeDefaultTargets = map (e: normalise e.target) (entries "writeDefault");
        writeKeysTargets = map (e: normalise e.target) (entries "writeKeys");
        readOnlyDirs = map (e: normalise e.target) (lib.filter (e: e.readOnly) (entries "overlay"));
        families = {
          overlay = overlayTargets;
          hide = hideTargets;
          writeDefault = writeDefaultTargets;
          writeKeys = writeKeysTargets;
        };
        allTargets =
          overlayTargets ++ hideTargets ++ passthroughDirs ++ writeDefaultTargets ++ writeKeysTargets;
        duplicated = lib.concatMap (
          a:
          lib.concatMap (
            b:
            lib.optionals (a < b) (
              map (t: "the path `${t}` cannot be used in both `${a}` and `${b}` simultaneously") (
                lib.intersectLists families.${a} families.${b}
              )
            )
          ) (lib.attrNames families)
        ) (lib.attrNames families);
        shadowed = lib.concatMap (
          dir:
          map (t: "the overlay target `${t}` cannot be inside the passthrough directory `${dir}`") (
            lib.filter (t: within t dir) overlayTargets
          )
          ++ map (t: "the hidden path `${t}` cannot be inside the passthrough directory `${dir}`") (
            lib.filter (t: within t dir) hideTargets
          )
        ) passthroughDirs;
        unwritable = lib.concatMap (
          dir:
          map (t: "the written path `${t}` cannot be inside the read-only overlay `${dir}`") (
            lib.filter (t: within t dir && t != dir) (writeDefaultTargets ++ writeKeysTargets)
          )
        ) readOnlyDirs;
        oneSource =
          lib.concatMap
            (
              family:
              map (e: "`${family}.${e.target}` must set exactly one of `source` or `text`") (
                lib.filter (e: (e.source == null) == (e.text == null)) (entries family)
              )
            )
            [
              "overlay"
              "writeDefault"
            ];
        rootEntries = lib.filter (e: normalise e.target == "") (entries "overlay");
        root = lib.concatMap (
          e:
          lib.optional (
            e.text != null
          ) "`overlay.\"${e.target}\"` is the ${loc} root, which is a directory, so it cannot use `text`"
          ++ lib.optional e.readOnly "`overlay.\"${e.target}\"` is the ${loc} root, which cannot be `readOnly`"
        ) rootEntries;
        messages =
          map (t: "`${t}` must be inside the ${loc}") (
            lib.filter outside overlayTargets
            ++ lib.filter unsafe (hideTargets ++ passthroughDirs ++ writeDefaultTargets ++ writeKeysTargets)
          )
          ++ root
          ++ duplicated
          ++ shadowed
          ++ unwritable
          ++ oneSource;
        mkEntries =
          family:
          map (e: {
            target = normalise e.target;
            source = "${resolveSource e}";
            inherit (e) executable;
          }) (lib.filter (e: resolveSource e != null) (entries family));
      in
      {
        imports = [
          (lib.mkRemovedOptionModule [ "place" ]
            "Use `overlay` for mode `\"enforce\"`, `overlay` with `readOnly = true` for `\"lock\"` and `writeDefault` for `\"seed\"`."
          )
          (lib.mkRenamedOptionModule [ "remove" ] [ "hide" ])
          (lib.mkRenamedOptionModule [ "patch" ] [ "writeKeys" ])
        ];

        options = {
          overlay = lib.mkOption {
            type = types.attrsOf (overlayEntry loc);
            default = { };
            example = lib.literalExpression ''
              {
                "winhttp.dll".source = ./bepinex/winhttp.dll;
                "BepInEx/core".source = ./bepinex/BepInEx/core;
              }
            '';
            description = ''
              Files and directories to add or replace while this app runs. The real files aren't changed.

              Changes the app makes to files from `overlay` are undone at the next launch. Anything else it writes in the same directories is kept in `$XDG_DATA_HOME/steam-config-nix/apps/<app ID or slug>/writes/${loc}`. Use `passthrough` for saves.
            '';
          };
          hide = lib.mkOption {
            type = types.listOf types.str;
            default = [ ];
            example = [ "movies/intro.bik" ];
            description = ''
              Files and directories to hide from this app while it runs. The real files aren't changed. Anything the app writes in the same directories is kept in `$XDG_DATA_HOME/steam-config-nix/apps/<app ID or slug>/writes/${loc}`.
            '';
          };
          passthrough = lib.mkOption {
            type = types.listOf types.str;
            default = [ ];
            example = [ "Saves" ];
            description = ''
              Directories this app can write to directly, for saves and other files that Steam Cloud syncs. Directories that don't exist are created.
            '';
          };
          writeDefault = lib.mkOption {
            type = types.attrsOf (writeDefaultEntry loc);
            default = { };
            example = lib.literalExpression ''
              {
                "BepInEx/config/MoreCompany.cfg".source = ./MoreCompany.cfg;
              }
            '';
            description = ''
              Files and directories to write when they don't exist yet. Existing ones are never changed, so delete one to have it written again.
            '';
          };
          writeKeys = lib.mkOption {
            type = types.attrsOf (writeKeysEntry loc);
            default = { };
            example = lib.literalExpression ''
              {
                "Engine.ini" = {
                  format = "ini";
                  content."Engine.Console".ConsoleKey = "F9";
                };
              }
            '';
            description = ''
              Keys to set in this app's own config files before every launch. Other keys aren't changed.

              The original file is kept in `$XDG_DATA_HOME/steam-config-nix/apps/<app ID or slug>/originals/${loc}`, and isn't restored when you remove the file from `writeKeys`.
            '';
          };
          messages = lib.mkOption {
            type = types.listOf types.str;
            default = map (m: "${locPath}: ${m}") messages;
            readOnly = true;
            internal = true;
            visible = false;
          };
          assertions = lib.mkOption {
            type = types.listOf types.attrs;
            default = [ ];
            internal = true;
            visible = false;
          };
          warnings = lib.mkOption {
            type = types.listOf types.str;
            default = [ ];
            internal = true;
            visible = false;
          };
          spec = lib.mkOption {
            type = types.nullOr types.attrs;
            default =
              if allTargets == [ ] then
                null
              else
                {
                  layer =
                    if overlayTargets == [ ] then
                      null
                    else
                      pkgs.runCommand "steam-config-nix-files-${appKey}-${loc}" { } (
                        lib.concatMapStrings (e: ''
                          mkdir -p "$out"/${lib.escapeShellArg (dirOf e.target)}
                          cp -rT ${e.source} "$out"/${lib.escapeShellArg e.target}
                          chmod -R u+w "$out"
                          ${lib.optionalString (e.executable != null)
                            ''find "$out"/${lib.escapeShellArg e.target} -type f -exec chmod ${
                              if e.executable then "+x" else "-x"
                            } {} +''
                          }
                        '') (lib.sort (a: b: a.target < b.target) (mkEntries "overlay"))
                      );
                  overlay = map (e: {
                    target = normalise e.target;
                    inherit (e) readOnly;
                  }) (entries "overlay");
                  hide = hideTargets;
                  passthrough = passthroughDirs;
                  writeDefault = mkEntries "writeDefault";
                  writeKeys = map (e: {
                    target = normalise e.target;
                    inherit (e) format content createIfMissing;
                  }) (entries "writeKeys");
                };
            readOnly = true;
            internal = true;
            visible = false;
          };
        };
      }
    );

  locations = lib.filterAttrs (_: l: l.spec != null) (
    lib.optionalAttrs isSteam { game = config.files.game; } // { prefix = config.files.prefix; }
  );
  spec = {
    key = appKey;
    inherit (config) name;
    appId = if isSteam then config.id else null;
    bwrap = lib.getExe' pkgs.bubblewrap "bwrap";
    inherit (steamConfig) notifySend;
    locations = lib.mapAttrs (_: l: l.spec) locations;
  };
in
{
  options = {
    files =
      lib.optionalAttrs isSteam {
        game = lib.mkOption {
          type = location "game";
          default = { };
          description = "Files in this app's install directory.";
        };
      }
      // {
        prefix = lib.mkOption {
          type = location "prefix";
          default = { };
          description = "Files in this app's Proton prefix, relative to its `pfx` directory. Skipped until the prefix exists.";
        };
      };

    filesSpec = lib.mkOption {
      type = types.nullOr types.package;
      default =
        if locations == { } then
          null
        else
          pkgs.writeText "steam-config-nix-files-${spec.key}.json" (lib.toJSON spec);
      readOnly = true;
      internal = true;
      visible = false;
    };
  };

  config.assertions =
    map (m: {
      assertion = false;
      message = m;
    }) (lib.concatMap (l: l.messages) (lib.attrValues config.files))
    ++ lib.concatMap (l: l.assertions) (lib.attrValues config.files);
  config.warnings = lib.concatMap (l: l.warnings) (lib.attrValues config.files);
}
