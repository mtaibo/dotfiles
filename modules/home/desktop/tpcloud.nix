{ config, lib, ... }:
let
  # SUPER+T is the mail where there is Thunderbird (Miguel's account).
  mail = config.programs.thunderbird.enable;
in {
  # The terminal app of the tpcloud binary installed from
  # tpcloud.migueltaibo.com/get (in /usr/local/bin, outside Nix).
  wayland.windowManager.hyprland.settings.bindd = [
    "${if mail then "SUPER SHIFT" else "SUPER"}, T, Abrir TPCloud, exec, kitty --class tpcloud -e /usr/local/bin/tpcloud"
  ] ++ lib.optional mail
    # Goes to its window if it's open, on any workspace.
    "SUPER, T, Correo, exec, hyprctl dispatch focuswindow class:thunderbird | grep -qx ok || thunderbird";
  dotfiles.english = {
    "Abrir TPCloud" = "Open TPCloud";
    "Correo" = "Mail";
  };
}
