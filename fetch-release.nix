# Downloads a release's tarball from the private releases repo, as a fixed-output build pinned to
# its SHA-256. A private repo's plain download link answers 404 even with a token, so it goes
# through the release-asset API (https://docs.github.com/en/rest/releases/assets).
#
# The token is read inside the build from tokenFile, which the host bind-mounts into the sandbox
# (the module adds it to nix.settings.extra-sandbox-paths). The derivation names the path, never
# the content, and the output is checked against the hash, so the token reaches no store path.
# It isn't on a command line either (curl reads it from its config on stdin), and curl -L sends
# no Authorization header on the redirect to another host, GitHub's storage.
{
  lib,
  stdenvNoCC,
  curl,
  cacert,
  version,
  # The asset's API URL: https://api.github.com/repos/<owner>/<repo>/releases/assets/<id>
  assetUrl,
  # The tarball's SHA-256, as SHA256SUMS lists it.
  sha256,
  tokenFile,
  repository ? "holy-moly-lab/holy-ci-releases",
}:

stdenvNoCC.mkDerivation {
  name = "holy-ci-${version}-linux-amd64.tar.gz";
  nativeBuildInputs = [ curl ];

  outputHashMode = "flat";
  outputHashAlgo = "sha256";
  outputHash = sha256;

  inherit
    version
    assetUrl
    tokenFile
    repository
    ;
  SSL_CERT_FILE = "${cacert}/etc/ssl/certs/ca-bundle.crt";
  preferLocalBuild = true;

  buildCommand = ''
    fail() {
      echo "can't fetch HolyCI $version from $repository: check services.holy-ci.releasesTokenFile (a token with Contents: read on that repo): $1" >&2
      exit 1
    }
    [ -e "$tokenFile" ] ||
      fail "$tokenFile isn't in the build sandbox; add it to nix.settings.extra-sandbox-paths, which the module does once it's switched to"
    [ -r "$tokenFile" ] || fail "the build user can't read $tokenFile"
    token="$(tr -d ' \t\r\n' <"$tokenFile")"
    [ -n "$token" ] || fail "$tokenFile is empty"
    # printf is the shell's own, so the token is in no process's arguments.
    status="$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
      curl --config - --silent --show-error --location --proto '=https' --retry 3 \
        --header 'Accept: application/octet-stream' --header 'X-GitHub-Api-Version: 2022-11-28' \
        --output "$out" --write-out '%{http_code}' "$assetUrl")" ||
      fail "the download failed"
    unset token
    case "$status" in
      200) ;;
      401 | 403 | 404) rm -f "$out"; fail "GitHub answered $status: the token is wrong, expired, or can't read that repo" ;;
      *) rm -f "$out"; fail "GitHub answered $status" ;;
    esac
  '';

  meta.platforms = lib.platforms.linux;
}
