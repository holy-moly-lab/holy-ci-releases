# What the module's parts work out from the options, in one place so they agree.
{
  config,
  lib,
  options,
}:

let
  cfg = config.services.holy-ci;

  # The port of an address written as IP:PORT, :PORT or [IPv6]:PORT.
  portOf = address: lib.toInt (lib.last (lib.splitString ":" address));

  has = path: lib.hasAttrByPath path cfg.node.settings;

  # mkOption's default sits at mkOptionDefault's priority; anything set in a configuration is
  # stronger.
  sliceSetHere = options.services.holy-ci.slice.highestPrio < (lib.mkOptionDefault null).priority;

  vmSlice =
    if
      has [
        "systemd"
        "slice"
      ]
    then
      cfg.node.settings.systemd.slice
    else
      cfg.slice;

  nodePort = portOf cfg.coordinator.nodeListen;

  # A Nix path, or a string naming one: the store path builtins.toJSON would otherwise write.
  isStorePath = v: builtins.isPath v || (builtins.isString v && lib.hasPrefix builtins.storeDir v);

  # Each image whose Dockerfile is in the store gets a file of its own beside holy-ci.yaml, named
  # for the image, so the coordinator reads it from /etc/holy-ci as it would a file of its own.
  images = cfg.coordinator.settings.images or [ ];
  fromStore = lib.filter (i: i ? dockerfile && i ? name && isStorePath i.dockerfile) images;
  dockerfileName = image: "${image.name}.Dockerfile";
in
{
  inherit
    portOf
    has
    sliceSetHere
    vmSlice
    nodePort
    ;

  dashboardPort = if cfg.coordinator.listen == null then 7080 else portOf cfg.coordinator.listen;

  # The node's file: its settings, with what the module's own options say.
  nodeSettings = lib.recursiveUpdate cfg.node.settings (
    {
      systemd.slice = vmSlice;
    }
    // lib.optionalAttrs (cfg.node.joinTokenFile != null) { token_file = cfg.node.joinTokenFile; }
    # The coordinator on this host signs the node itself (coordinator.nix), so the node dials it there.
    //
      lib.optionalAttrs
        (
          cfg.coordinator.enable
          && !has [
            "fleet"
            "coordinators"
          ]
        )
        {
          fleet.coordinators = [ "https://127.0.0.1:${toString nodePort}" ];
        }
  );

  dockerfiles = lib.listToAttrs (
    map (i: lib.nameValuePair (dockerfileName i) i.dockerfile) fromStore
  );

  coordinatorSettings =
    cfg.coordinator.settings
    // lib.optionalAttrs (images != [ ]) {
      images = map (
        i: if lib.elem i fromStore then i // { dockerfile = dockerfileName i; } else i
      ) images;
    };
}
