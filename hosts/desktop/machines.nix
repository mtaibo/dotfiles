# TPCloud's Machines: tells the network whether this desktop is on, in which mode and how it's doing.
# `tpcloud machines add` registers it once (its token stays in /var/lib/tpcloud-machine, root's only).
let
  config = "/var/lib/tpcloud-machine/config.json";
  agent = {
    unitConfig.ConditionPathExists = config;
    serviceConfig = {
      DynamicUser = true;
      LoadCredential = "config:${config}";
      CapabilityBoundingSet = "";
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" ];
    };
  };
in {
  systemd.services.tpcloud-machine = agent // {
    description = "Tells the TPCloud network how this computer is";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    # Stopped before what it needs to say goodbye when the computer shuts down.
    after = [ "network.target" "network-online.target" "nss-lookup.target" "dbus.service" "tailscaled.service" ];
    startLimitIntervalSec = 0;
    serviceConfig = agent.serviceConfig // {
      ExecStart = "/usr/local/bin/tpcloud machines run";
      Restart = "always";
      RestartSec = 15;
      TimeoutStopSec = 8;
    };
  };

  systemd.services.tpcloud-machine-sleep = agent // {
    description = "Tells the TPCloud network this computer is going to sleep";
    wantedBy = [ "sleep.target" ];
    before = [ "sleep.target" ];
    serviceConfig = agent.serviceConfig // {
      Type = "oneshot";
      ExecStart = "-/usr/local/bin/tpcloud machines bye sleep";
      TimeoutStartSec = 5;
    };
  };
}
