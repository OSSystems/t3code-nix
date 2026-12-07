{
  description = "T3 Code stable releases with direnv support";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      packageNames = lib.attrNames (
        lib.filterAttrs (
          name: type: type == "directory" && builtins.pathExists ./packages/${name}/package.nix
        ) (builtins.readDir ./packages)
      );

      # A package that replaces a nixpkgs package of the same name receives
      # the nixpkgs one, so it can override it instead of repeating it.
      callPackages =
        final: prev:
        lib.genAttrs packageNames (
          name:
          final.callPackage ./packages/${name}/package.nix (
            lib.optionalAttrs (prev ? ${name}) { ${name} = prev.${name}; }
          )
        );
    in
    {
      overlays.default =
        final: prev:
        callPackages final prev
        // {
          t3code-server = final.t3code.server;
        };

      packages = forAllSystems (
        pkgs:
        callPackages pkgs pkgs
        // {
          default = self.packages.${pkgs.stdenv.hostPlatform.system}.t3code;
          # The server alone, without the desktop app, for hosts that only serve it.
          t3code-server = self.packages.${pkgs.stdenv.hostPlatform.system}.t3code.server;
        }
      );

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
