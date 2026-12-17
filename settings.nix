# A settings file written from Nix and checked with the release's own `holy-ci config check`
# when the system builds, so a typo fails the rebuild with the checker's FILE:LINE:COLUMN line
# instead of the service.
{
  pkgs,
  package,
}:

{
  # The file's name under /etc/holy-ci: holy-ci.yaml or node.yaml.
  name,
  settings,
  # --node for a node's file.
  checkFlags ? [ ],
  # Files the check reads beside it, by their name in /etc/holy-ci: the images' Dockerfiles.
  besides ? { },
}:

let
  yaml = (pkgs.formats.yaml { }).generate name settings;
in
pkgs.runCommand "holy-ci-${name}"
  {
    nativeBuildInputs = [ package ];
    preferLocalBuild = true;
  }
  ''
    # The check reads a relative Dockerfile from the file's own folder, as the coordinator reads
    # /etc/holy-ci, so the stage has the same layout.
    mkdir stage
    cp ${yaml} stage/${name}
    ${pkgs.lib.concatStrings (
      pkgs.lib.mapAttrsToList (file: src: "cp ${src} stage/${pkgs.lib.escapeShellArg file}\n") besides
    )}
    cd stage
    holy-ci config check ${pkgs.lib.escapeShellArgs checkFlags} ${name} >&2
    cp ${name} "$out"
  ''
