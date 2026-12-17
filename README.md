# HolyCI releases

HolyCI's releases for linux/amd64, and the NixOS flake of each one. This commit is the flake of
HolyCI 0.1.4, tagged `v0.1.4`. The default branch is the flake of the latest stable
release, so an input without a tag follows it.

```nix
inputs.holy-ci.url = "github:holy-moly-lab/holy-ci-releases/v0.1.4";
inputs.holy-ci.inputs.nixpkgs.follows = "nixpkgs";
```

Import `holy-ci.nixosModules.default` and set `services.holy-ci`. The module downloads this
release's tarball from its public link, pinned to its SHA-256. A private copy of this repo needs
a read-only token in `services.holy-ci.releasesTokenFile`.
