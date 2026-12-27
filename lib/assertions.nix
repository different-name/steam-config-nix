{
  lib,
  enabledApps,
  enabledNonSteamApps,
}:
let
  allApps = lib.attrValues enabledApps ++ lib.attrValues enabledNonSteamApps;
  keyedApps = lib.filter (app: app.appKey != "") allApps;

  duplicates =
    items:
    lib.attrNames (
      lib.filterAttrs (_: n: n > 1) (
        lib.foldl' (acc: k: acc // { ${k} = (acc.${k} or 0) + 1; }) { } items
      )
    );

  duplicateIds = duplicates (map (app: toString app.id) allApps);
  nonSteamKeys = map (app: app.appKey) (lib.attrValues enabledNonSteamApps);
  duplicateKeys = lib.filter (k: lib.elem k nonSteamKeys) (
    duplicates (map (app: app.appKey) keyedApps)
  );
  duplicateTargets = duplicates (
    map (app: app.systemd.target.name) (lib.filter (app: app.systemd.enable) keyedApps)
  );
in
[
  {
    assertion = duplicateIds == [ ];
    message = "programs.steam-config: app ID used more than once across apps and nonSteamApps: ${lib.concatStringsSep ", " duplicateIds}";
  }
  {
    assertion = duplicateKeys == [ ];
    message = "programs.steam-config: more than one app has the key ${lib.concatStringsSep ", " duplicateKeys}. A Steam app's key is its ID and a non-Steam app's is its attribute name lowercased with `-` for anything outside a-z0-9, so a non-Steam name that only differs outside a-z0-9 or equals a Steam app ID needs a different name.";
  }
  {
    assertion = duplicateTargets == [ ];
    message = "programs.steam-config: systemd target name used more than once: ${lib.concatStringsSep ", " duplicateTargets}";
  }
]
