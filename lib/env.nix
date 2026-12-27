{ lib }:
let
  keepPath = import ./keep-path.nix { inherit lib; };
  render = v: if lib.isFloat v then lib.toJSON v else keepPath v;
  base =
    with lib.types;
    lazyAttrsOf (
      nullOr (oneOf [
        str
        path
        int
        float
        bool
      ])
    );
  validName = n: n != "" && !lib.hasInfix "=" n;
in
{
  type = lib.types.addCheck base (v: lib.all validName (lib.attrNames v)) // {
    description = "${base.description} with non-empty names containing no \"=\"";
  };

  toSpec = lib.mapAttrs (_: v: if v == null then null else render v);
}
