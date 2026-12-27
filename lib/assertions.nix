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
    message = "programs.steam-config: app IDs must be unique, set a different `id` or `seed`: ${lib.concatStringsSep ", " duplicateIds}";
  }
  {
    assertion = duplicateKeys == [ ];
    message = "programs.steam-config: a non-Steam app's `slug` must be unique and not match a Steam app's ID: ${lib.concatStringsSep ", " duplicateKeys}";
  }
  {
    assertion = duplicateTargets == [ ];
    message = "programs.steam-config: `systemd.target.name` must be unique across apps with `systemd.enable`: ${lib.concatStringsSep ", " duplicateTargets}";
  }
]
