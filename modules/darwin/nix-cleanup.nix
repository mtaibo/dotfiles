{ ... }: {
  # Determinate manages Nix here (nix.enable = false), so nix-darwin's nix.gc
  # isn't available. Sundays at 13:00, or on wake if the Mac was asleep: keep
  # the last 5 system generations and delete everything nothing uses.
  launchd.daemons.nix-cleanup = {
    script = ''
      nix=/nix/var/nix/profiles/default/bin
      $nix/nix-env -p /nix/var/nix/profiles/system --delete-generations +5
      $nix/nix-collect-garbage
    '';
    serviceConfig = {
      StartCalendarInterval = [ { Weekday = 0; Hour = 13; Minute = 0; } ];
      ProcessType = "Background";
      LowPriorityIO = true;
      StandardOutPath = "/var/log/nix-cleanup.log";
      StandardErrorPath = "/var/log/nix-cleanup.log";
    };
  };
}
