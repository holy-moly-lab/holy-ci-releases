# The coordinator's unit and the fleet's file, and, on a host with both roles, the signing of the
# local node by the local fleet CA, as install.sh does it.
{
  config,
  lib,
  options,
  pkgs,
  utils,
  ...
}:

let
  cfg = config.services.holy-ci;
  derived = import ./derived.nix { inherit config lib options; };
  package = cfg.finalPackage;
  github = cfg.coordinator.github;

  fleetFile = import ./settings.nix { inherit pkgs package; } {
    name = "holy-ci.yaml";
    settings = derived.coordinatorSettings;
    besides = derived.dockerfiles;
  };

  flags = [
    "--config"
    "/etc/holy-ci/holy-ci.yaml"
    "--data-dir"
    cfg.dataDir
    "--node-listen"
    cfg.coordinator.nodeListen
    # This configuration decides which machine runs the coordinator: the coordinator refuses a
    # move of the role, which would leave it naming the old one.
    "--managed-by-nixos"
  ]
  ++ lib.optionals (cfg.coordinator.listen != null) [
    "--listen"
    cfg.coordinator.listen
  ]
  ++ lib.concatMap (a: [
    "--node-address"
    a
  ]) cfg.coordinator.nodeAddresses
  ++ lib.optionals (cfg.coordinator.appKeyFile != null) [
    "--github-org"
    github.org
    "--github-app-id"
    (toString github.appId)
    "--github-installation-id"
    (toString github.installationId)
    "--github-app-key-file"
    cfg.coordinator.appKeyFile
  ];
in
{
  config = lib.mkMerge [
    (lib.mkIf (cfg.enable && cfg.coordinator.enable) {
      environment.etc = {
        "holy-ci/holy-ci.yaml".source = fleetFile;
      }
      // lib.mapAttrs' (
        name: src: lib.nameValuePair "holy-ci/${name}" { source = src; }
      ) derived.dockerfiles;

      systemd.services.holy-ci-coordinator = {
        description = "HolyCI coordinator";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        # The coordinator applies holy-ci.yaml live, on a change or SIGHUP, so a change to the
        # settings alone reloads it; only its flags or its package restart it.
        reloadTriggers = [ fleetFile ] ++ lib.attrValues derived.dockerfiles;
        serviceConfig = {
          ExecStart = utils.escapeSystemdExecArgs (
            [
              "${package}/bin/holy-ci"
              "coordinator"
            ]
            ++ flags
          );
          ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
          User = "root";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    })

    # A node on the coordinator's own host needs no token and no listed key: the local CA signs
    # it, as install.sh does. It runs at each start of the node, which harmlessly renews the
    # certificate, as the node's key never changes.
    (lib.mkIf (cfg.enable && cfg.coordinator.enable && cfg.node.enable) {
      systemd.services.holy-ci-node-sign = {
        description = "Sign this host's HolyCI node with the local fleet CA";
        wantedBy = [ "holy-ci-node.service" ];
        partOf = [ "holy-ci-node.service" ];
        after = [
          "holy-ci-node.service"
          "holy-ci-coordinator.service"
        ];
        path = [ package ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "root";
        };
        script = ''
          data=${lib.escapeShellArg cfg.dataDir}
          csr="$data/node/node.csr"
          # The node makes its key and request at start, the coordinator its CA.
          waited=0
          until [ -f "$csr" ] && [ -f "$data/pki/ca.crt" ]; do
            if [ "$waited" -ge 30 ]; then
              echo "the node made no certificate request in 30 s: see journalctl -u holy-ci-node and journalctl -u holy-ci-coordinator" >&2
              exit 1
            fi
            sleep 1
            waited=$((waited + 1))
          done
          signing="$(mktemp -d "$data/node/.sign.XXXXXX")"
          trap 'rm -rf "$signing"' EXIT
          holy-ci node-cert sign "$csr" --out "$signing" --data-dir "$data" >/dev/null
          signed=""
          for file in "$signing"/*.crt; do
            [ "''${file##*/}" = ca.crt ] || signed="$file"
          done
          if [ -z "$signed" ] || [ ! -f "$signing/ca.crt" ]; then
            echo "holy-ci node-cert sign wrote no certificate" >&2
            exit 1
          fi
          # The CA first: a node.crt next to an old ca.crt would fail to verify. The node reads
          # both on each dial, so it needs no restart.
          mv "$signing/ca.crt" "$data/node/ca.crt"
          mv "$signed" "$data/node/node.crt"
        '';
      };
    })
  ];
}
