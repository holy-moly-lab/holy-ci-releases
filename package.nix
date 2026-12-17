# A HolyCI release's linux/amd64 tarball, unpacked as it is: bin/ (holy-ci, holy-ci-guest,
# cloud-hypervisor) and guest/. Nothing is built: the binaries are static, so nothing is patched
# either, and the layout stays the one install.sh reads (docs/operations/release.md).
{
  lib,
  stdenvNoCC,
  # The release tarball: a local file, or what fetch-release.nix downloads.
  src,
  version ? lib.removeSuffix "-linux-amd64" (
    lib.removePrefix "holy-ci-" (lib.removeSuffix ".tar.gz" (baseNameOf (toString src)))
  ),
}:

stdenvNoCC.mkDerivation {
  pname = "holy-ci";
  inherit version src;

  # GNU tar keeps scratch.ext4 sparse; the tarball's one top folder becomes the source root.
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    for f in bin/holy-ci bin/holy-ci-guest bin/cloud-hypervisor guest; do
      [ -e "$f" ] || { echo "$src isn't a HolyCI release tarball: it has no $f" >&2; exit 1; }
    done
    mkdir -p "$out"
    cp -a --sparse=always . "$out"
    runHook postInstall
  '';

  meta = {
    description = "HolyCI: GitHub Actions jobs in throwaway VMs, from a release's prebuilt binaries";
    platforms = [ "x86_64-linux" ];
    mainProgram = "holy-ci";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
