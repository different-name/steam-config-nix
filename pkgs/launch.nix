{ lib, rustPlatform }:
rustPlatform.buildRustPackage {
  pname = "steam-config-launch";
  version = (lib.importTOML ../Cargo.toml).workspace.package.version;
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../Cargo.toml
      ../Cargo.lock
      ../crates
    ];
  };
  cargoLock.lockFile = ../Cargo.lock;
  cargoBuildFlags = [
    "-p"
    "steam-config-launch"
  ];
  cargoTestFlags = [
    "-p"
    "steam-config-launch"
  ];
  meta = {
    description = "Launch step that applies a Steam app's launch options and serves its files";
    homepage = "https://github.com/different-name/steam-config-nix";
    license = lib.licenses.gpl3Plus;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "steam-config-launch";
  };
}
