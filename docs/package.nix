{
  lib,
  pkgs,
  stdenv,
  hugo,
  hextra,
  mkSearch,
  homeModules,
  nixosOptionsDoc,
  fetchurl,
  fetchzip,
}:
let
  siteUrl = "https://different-name.github.io/steam-config-nix/";
  # cut out of the one url rather than spelling the prefix out in a second place
  basePath =
    "/"
    + lib.concatStringsSep "/" (
      lib.drop 1 (
        lib.filter (s: s != "") (lib.splitString "/" (lib.last (lib.splitString "://" siteUrl)))
      )
    );

  optionsJson = import ./options.nix {
    inherit
      lib
      pkgs
      nixosOptionsDoc
      homeModules
      ;
  };

  search = mkSearch {
    optionsJSON = optionsJson;
    urlPrefix = "https://github.com/different-name/steam-config-nix/blob/main/";
    baseHref = "${basePath}/search/";
    title = "steam-config-nix options";
    hashLocation = true;
  };

  # hextra pulls this from a cdn at build time, which a sandboxed build cannot do
  flexsearch = fetchurl {
    url = "https://cdn.jsdelivr.net/npm/flexsearch@0.8.143/dist/flexsearch.bundle.min.js";
    hash = "sha256-Qz6UGopXPruZMfwW/HUmara5P1aawvtPPcZoguBBb0w=";
  };

  onest = fetchzip {
    url = "https://registry.npmjs.org/@fontsource-variable/onest/-/onest-5.3.2.tgz";
    hash = "sha256-YtKQ8kYot35ix3jYzcQI+8xMxcRNjcksffXMK5ktavw=";
  };

  mapleMono = fetchzip {
    url = "https://registry.npmjs.org/@fontsource/maple-mono/-/maple-mono-5.3.1.tgz";
    hash = "sha256-rg6S4tzbMnpMqTKJV0lJjBaeZp/O0gzOVPUQSc14QwY=";
  };
in
stdenv.mkDerivation {
  name = "steam-config-nix-docs";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.difference ./. (
      lib.fileset.unions [
        ./flake.nix
        ./flake.lock
        ./options.nix
        ./package.nix
        ./css
      ]
    );
  };

  nativeBuildInputs = [ hugo ];

  buildPhase = ''
    runHook preBuild

    mkdir -p themes
    ln -s ${hextra} themes/hextra
    install -Dm644 ${flexsearch} assets/js/flexsearch.bundle.min.js

    install -Dm644 -t static/fonts \
      ${onest}/files/onest-latin-wght-normal.woff2 \
      ${mapleMono}/files/maple-mono-latin-{400-normal,400-italic,600-normal}.woff2
    install -Dm644 ${onest}/LICENSE static/fonts/onest-license.txt
    install -Dm644 ${mapleMono}/LICENSE static/fonts/maple-mono-license.txt

    # hextra does not resolve @import in custom.css
    for page in site search; do
      cat ${./css/tokens.css} ${./css}/$page.css > $page.css
      substituteInPlace $page.css --replace-fail '@fonts@' '${basePath}/fonts'
    done
    install -Dm644 site.css assets/css/custom.css

    HUGO_CACHEDIR="$TMPDIR/hugo-cache" hugo \
      --baseURL "${siteUrl}" \
      --destination "$out" \
      --logLevel warn

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    cp -r ${search} $out/search
    chmod -R u+w $out/search

    # the search app has no theming or navigation hooks, so both are injected into its page
    # hashed like the app's own stylesheets, or a cached copy hides the change
    css="steam-config-nix.$(sha256sum search.css | cut -c1-16).css"
    install -Dm644 search.css "$out/search/$css"
    substituteInPlace $out/search/index.html \
      --replace-fail '</head>' \
        "<link rel=\"stylesheet\" href=\"$css\"></head>" \
      --replace-fail '<app-root>' \
        '<a class="scn-back" href="${basePath}/docs/getting-started/">Guide</a><app-root>'

    runHook postInstall
  '';

  passthru = { inherit basePath optionsJson; };
}
