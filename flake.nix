# The flake.nix of each HolyCI release. The release's packing copies it, the module's files and
# a release.json naming the release's tarball into a folder that Publish commits to
# holy-moly-lab/holy-ci-releases and tags vX.Y.Z (docs/operations/release.md). Its name keeps
# nix/ from being a flake itself.
#
# Its only input is nixpkgs: evaluating it reads nothing from holy-ci's source, and the module
# downloads the release's own tarball, pinned to its SHA-256 (ADR 0029).
{
  description = "HolyCI: GitHub Actions jobs in throwaway VMs, from a release's prebuilt binaries";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { nixpkgs, ... }:
    let
      release = nixpkgs.lib.importJSON ./release.json;
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      # services.holy-ci; it fetches this release with services.holy-ci.releasesTokenFile.
      nixosModules.default = ./module.nix;

      # The release unpacked, fetched with a read-only token at the path the docs use. The module
      # doesn't use it; .override { src = …; } runs a tarball you downloaded instead.
      packages.x86_64-linux.default = pkgs.callPackage ./package.nix {
        src = pkgs.callPackage ./fetch-release.nix {
          inherit (release) version assetUrl sha256;
          tokenFile = "/run/secrets/holy-ci-releases";
        };
        inherit (release) version;
      };
    };
}
