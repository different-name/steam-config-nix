{
  self,
  pkgs,
  system,
}:
let
  patcher = "${self.packages.${system}.steam-config-patcher}/bin/steam-config-patcher";
  cover = pkgs.writeText "cover.png" "art";
  icon = pkgs.writeText "icon.png" "icon";
  compatTool = pkgs.writeTextDir "compatibilitytool.vdf" ''
    "compatibilitytools"
    {
      "compat_tools"
      {
        "scn_tool"
        {
          "install_path" "."
          "display_name" "SCN tool"
          "from_oslist" "windows"
          "to_oslist" "linux"
        }
      }
    }
  '';
  fakeData = pkgs.runCommand "vm-fakedata" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    mkdir -p $out/icons/hicolor/32x32/apps
    magick -size 32x32 xc:red $out/icons/hicolor/32x32/apps/steam.png
  '';
  fakeSteam = pkgs.writeShellScript "fake-steam" ''
    if [ "$1" = -shutdown ]; then
      ${pkgs.procps}/bin/pkill -x -u alice steam || true
    fi
  '';
  steamTree = pkgs.runCommand "vm-steam-tree" { } ''
    mkdir -p $out/config $out/userdata/1/config $out/steamapps
    cat > $out/config/config.vdf <<'EOF'
    "InstallConfigStore"
    {
      "Accessibility"
      {
        "DesktopUIScale" "1"
      }
      "Software"
      {
        "Valve"
        {
          "Steam"
          {
            "CompatToolMapping"
            {
              "620"
              {
                "config" ""
                "name" "user_tool"
                "priority" "250"
              }
            }
          }
        }
      }
    }
    EOF
    cat > $out/steamapps/libraryfolders.vdf <<'EOF'
    "libraryfolders"
    {
      "0"
      {
        "path" "/home/alice/.local/share/Steam"
        "label" ""
      }
    }
    EOF
    cat > $out/userdata/1/config/localconfig.vdf <<'EOF'
    "UserLocalConfigStore"
    {
      "Software"
      {
        "Valve"
        {
          "Steam"
          {
            "apps"
            {
              "620"
              {
                "LaunchOptions" "/bin/sh -c x /var/lib/steam-config-nix/apps/620/wrapper %command%"
              }
            }
          }
        }
      }
      "system"
      {
        "displayratesasbits" "0"
      }
    }
    EOF
    cat > $out/steamapps/appmanifest_620.acf <<'EOF'
    "AppState"
    {
      "appid" "620"
      "installdir" "Portal 2"
      "AutoUpdateBehavior" "0"
      "UserConfig"
      {
        "language" "english"
      }
    }
    EOF
  '';
  mkState =
    name: attrs:
    pkgs.writeText "${name}.json" (
      pkgs.lib.toJSON (
        {
          steam = "${fakeSteam}";
          notifySend = null;
        }
        // attrs
      )
    );
  full = scale: {
    onSteamRunning = "wait";
    desktopUiScale = scale;
    displayRatesAsBits = true;
    libraryFolders = [ "/home/alice/lib2" ];
    globalCompatTool = "GE-Proton";
    apps."620" = {
      compatTool.path = "${compatTool}";
      beta = "prerelease";
      language = "german";
      updateBehavior = 1;
      backgroundDownloads = 2;
      overlay = false;
      steamInput = 2;
      libraryIcon = true;
      artwork.cover = "${cover}";
    };
    shortcuts."4132570534" = {
      name = "probe";
      exe = "/opt/probe/run";
      dir = "/opt/probe";
      vr = true;
      overlay = false;
      icon = "${icon}";
    };
  };
  stateA = mkState "state-a" (full 1.25);
  stateA2 = mkState "state-a2" (full 1.5);
  stateA3 = mkState "state-a3" (full 1.75);
  stateS = mkState "state-s" (full 1.5 // { onSteamRunning = "skip"; });
  stateScale = mkState "state-scale" {
    onSteamRunning = "wait";
    desktopUiScale = 1.25;
  };
  stateB = mkState "state-b" {
    onSteamRunning = "close";
    apps = { };
    shortcuts = { };
    libraryFolders = [ ];
  };
  # as 0.6.0 wrote them
  oldManifest = pkgs.writeText "steam-config-nix-manifest.json" (
    pkgs.lib.toJSON {
      version = 2;
      managed_keys = [
        {
          file = "config";
          path = [
            "InstallConfigStore"
            "Software"
            "Valve"
            "Steam"
            "CompatToolMapping"
            "620"
          ];
          guard = [ "name" ];
          value = "user_tool";
        }
        {
          file = "localconfig";
          path = [
            "UserLocalConfigStore"
            "Software"
            "Valve"
            "Steam"
            "Apps"
            "620"
            "LaunchOptions"
          ];
          guard = [ ];
          value = "/bin/sh -c x /var/lib/steam-config-nix/apps/620/wrapper %command%";
        }
      ];
      shortcuts = [ ];
      grid_art = { };
    }
  );
  oldFiles = pkgs.writeText "steam-config-nix-files.json" (
    pkgs.lib.toJSON {
      version = 1;
      files = [
        {
          app_id = 620;
          location = "game";
          target = "a.cfg";
          op = "place";
          source_hash = null;
          had_backup = true;
          source_path = "${cover}";
        }
      ];
      dirs = [ ];
    }
  );
  script = pkgs.writeShellScript "patcher-vm-test" ''
    set -eux
    cd "$HOME"
    export XDG_DATA_DIRS="$HOME/fakedata"
    export LC_ALL=C
    ln -s ${fakeData} fakedata
    mkdir -p bin .steam .local/share
    printf '#!/bin/sh\nsleep "$1"\n' > bin/steam
    chmod +x bin/steam
    cp -r ${steamTree} .local/share/Steam
    chmod -R u+w .local/share/Steam
    ln -s "$HOME/.local/share/Steam" .steam/root
    steam=$HOME/.local/share/Steam
    config=$steam/config/config.vdf
    local=$steam/userdata/1/config/localconfig.vdf
    manifest=$steam/steamapps/appmanifest_620.acf
    folders=$steam/steamapps/libraryfolders.vdf
    shortcuts=$steam/userdata/1/config/shortcuts.vdf
    grid=$steam/userdata/1/config/grid
    prior=$HOME/.local/share/steam-config-nix/prior.json
    managedIcon=$HOME/.local/share/icons/hicolor/32x32/apps/steam-config-nix-620.png
    run() { ${patcher} "$@" 2>err; cat err; }
    present() { grep -qE "$@"; }
    absent() { if grep -E "$@"; then echo "unexpected match: $*"; exit 1; fi; }
    count() { grep -ac "$1" "$2" || true; }

    echo "== first run applies everything"
    run ${stateA}
    present '"DesktopUIScale"\s*"1.25"' "$config"
    present '"name"\s*"scn_tool"' "$config"
    absent 'user_tool' "$config"
    present '"displayratesasbits"\s*"1"' "$local"
    present '"OverlayAppEnable"\s*"0"' "$local"
    present '^\s*"-162396762"' "$local"
    absent '^\s*"4132570534"' "$local"
    present '"LaunchOptions"\s*""' "$local"
    present '"BetaKey"\s*"prerelease"' "$manifest"
    present '"path"\s*"/home/alice/lib2"' "$folders"
    test -d lib2
    test "$(count AppName "$shortcuts")" = 1
    grep -qaP '\x02appid\x00\xa6\x05\x52\xf6' "$shortcuts"
    test "$(readlink "$grid/620p.png")" = ${cover}
    test -f "$managedIcon"
    jq -e '.keys | map(select(.file == "config" and .path[-1] == "620")) | .[0].prior.name == "user_tool"' "$prior"
    jq -e '.shortcuts."1" == [4132570534] and .libraryFolders == ["/home/alice/lib2"]' "$prior"

    echo "== a second run writes nothing"
    cp -r "$steam" steam.before
    run ${stateA}
    grep -q 'already match' err
    diff -r steam.before "$steam"
    rm -r steam.before

    echo "== a skipped file is not reported as matching"
    mv "$config" config.away
    run ${stateA}
    grep -q 'skipping config.vdf' err
    if grep -q 'already match' err; then exit 1; fi
    mv config.away "$config"

    echo "== a missing file nothing is set for does not hide a match"
    lone=$HOME/lone
    mkdir -p "$lone/.steam"
    cp -r ${steamTree} "$lone/.steam/root"
    chmod -R u+w "$lone/.steam/root"
    mkdir -p "$lone/.steam/root/userdata/2/config"
    rm "$lone/.steam/root/steamapps/libraryfolders.vdf"
    HOME=$lone run ${stateScale}
    grep -q 'wrote config.vdf' err
    HOME=$lone run ${stateScale}
    grep -q 'already match' err
    absent 'skipping' err
    HOME=$lone run ${stateA}
    grep -q 'localconfig.vdf for user 2 is missing' err
    grep -q 'libraryfolders.vdf is missing' err

    echo "== a file skipped before the wait does not hide a match after it"
    cp "$local" local.kept
    sed -i 's/"displayratesasbits"\(\s*\)"1"/"displayratesasbits"\1"0"/' "$local"
    mv "$config" config.away
    bin/steam 300 &
    sleeper=$!
    sleep 1
    ${patcher} ${stateA} 2>err2 &
    waiting=$!
    sleep 3
    grep -q 'skipping config.vdf' err2
    mv config.away "$config"
    mv local.kept "$local"
    pkill -x -u alice steam
    wait $waiting
    wait $sleeper || true
    grep -q 'already match' err2

    echo "== wait holds the writes until steam exits"
    bin/steam 300 &
    sleeper=$!
    sleep 1
    ln -sfn ${stateA2} state.json
    ${patcher} state.json 2>err3 &
    waiting=$!
    sleep 3
    present '"DesktopUIScale"\s*"1.25"' "$config"
    grep -q 'waiting for it to exit' err3
    ln -sfn ${stateA3} state.json
    pkill -x -u alice steam
    wait $waiting
    wait $sleeper || true
    present '"DesktopUIScale"\s*"1.75"' "$config"

    echo "== close shuts steam down"
    bin/steam 300 &
    sleeper=$!
    sleep 1
    run ${stateB}
    if pgrep -x -u alice steam; then exit 1; fi
    wait $sleeper || true

    echo "== removal restores prior values"
    present '"DesktopUIScale"\s*"1"' "$config"
    present '"name"\s*"user_tool"' "$config"
    present '"displayratesasbits"\s*"0"' "$local"
    absent OverlayAppEnable "$local"
    absent BetaKey "$manifest"
    absent lib2 "$folders"
    test -d lib2
    test "$(count AppName "$shortcuts")" = 0
    test ! -e "$grid/620p.png"
    test ! -e "$managedIcon"
    jq -e '.keys == [] and .shortcuts."1" == [] and .libraryFolders == []' "$prior"

    echo "== a value the user changed is left alone"
    run ${stateA}
    sed -i 's/"DesktopUIScale"\(\s*\)"1.25"/"DesktopUIScale"\1"2"/' "$config"
    run ${stateB}
    present '"DesktopUIScale"\s*"2"' "$config"
    jq -e '[.keys[] | select(.path[-1] == "DesktopUIScale")] == []' "$prior"

    echo "== skip leaves the files and says so"
    run ${stateA}
    jq -e '.keys | length > 0' "$prior"
    cp "$config" config.before
    cp "$local" local.before
    bin/steam 300 &
    sleeper=$!
    sleep 1
    run ${stateS}
    grep -q "Steam is running, skipping Steam's settings" err
    cmp config.before "$config"
    cmp local.before "$local"
    present '"DesktopUIScale"\s*"1.25"' "$config"
    jq -e '(.keys | length > 0) and .shortcuts."1" == [4132570534]' "$prior"
    test -L "$grid/620p.png"
    pkill -x -u alice steam
    wait $sleeper || true
    run ${stateB}
    jq -e '.keys == []' "$prior"

    echo "== a missing steam dir is not a failure"
    mkdir empty
    HOME=$HOME/empty run ${stateA}
    grep -q 'has not been run' err

    echo "== the first run undoes what 0.6 set, later runs leave it alone"
    old=$HOME/old
    oldSteam=$old/.steam/root
    oldConfig=$oldSteam/config/config.vdf
    mkdir -p "$old/.steam"
    cp -r ${steamTree} "$oldSteam"
    chmod -R u+w "$oldSteam"
    mkdir -p "$oldSteam/steamapps/common/Portal 2" "$oldSteam/config/steam-config-nix-backups/620/game"
    cp ${cover} "$oldSteam/steamapps/common/Portal 2/a.cfg"
    echo original > "$oldSteam/config/steam-config-nix-backups/620/game/a.cfg"
    cp ${oldManifest} "$oldSteam/userdata/1/config/steam-config-nix-manifest.json"
    cp ${oldFiles} "$oldSteam/config/steam-config-nix-files.json"
    cp "$oldConfig" config.old
    HOME=$old run ${stateB}
    absent 'user_tool' "$oldConfig"
    absent 'LaunchOptions' "$oldSteam/userdata/1/config/localconfig.vdf"
    test "$(cat "$oldSteam/steamapps/common/Portal 2/a.cfg")" = original
    test -f "$old/.local/share/steam-config-nix/prior.json"
    cp config.old "$oldConfig"
    HOME=$old run ${stateB}
    present '"name"\s*"user_tool"' "$oldConfig"
    test -f "$oldSteam/userdata/1/config/steam-config-nix-manifest.json.old"
    test -f "$oldSteam/config/steam-config-nix-files.json.old"
    rm -r "$old/.local/share/steam-config-nix"
    HOME=$old run ${stateB}
    present '"name"\s*"user_tool"' "$oldConfig"

    echo "== concurrent runs"
    ( flock -x 9; sleep 5 ) 9> .local/share/steam-config-nix/patcher.lock &
    sleep 1
    run ${stateA}
    grep -q 'another patcher run is in progress' err
    echo "all passed"
  '';
in
pkgs.testers.runNixOSTest {
  name = "steam-config-patcher";
  nodes.machine = {
    users.users.alice = {
      isNormalUser = true;
      uid = 1001;
    };
    environment.systemPackages = [
      pkgs.util-linux
      pkgs.jq
      pkgs.procps
      pkgs.diffutils
    ];
  };
  testScript = ''
    machine.wait_for_unit("multi-user.target")
    status, out = machine.execute("su alice -c ${script} 2>&1")
    print(out)
    assert status == 0, f"exit {status}"
  '';
}
