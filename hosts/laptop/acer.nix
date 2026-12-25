# Acer Predator Helios 300 (PH315-54) firmware/WMI support: patched acer-wmi
# for the normal boot (turbo button, fans, platform profiles), predator_v4=1
# for Bazzite's signed acer_wmi in EAC boots, and GameMode profile switching.
{ config, pkgs, ... }:
let
  kernel = config.boot.kernelPackages.kernel;
  ppd = "${config.services.power-profiles-daemon.package}/bin/powerprofilesctl";

  acer-wmi = pkgs.stdenv.mkDerivation {
    pname = "acer-wmi-ph315-54";
    inherit (kernel) version src;
    nativeBuildInputs = kernel.moduleBuildDependencies;

    unpackPhase = ''
      tar xf $src --wildcards '*/drivers/platform/x86/acer-wmi.c' --strip-components=4
    '';

    postPatch = ''
      substituteInPlace acer-wmi.c --replace-fail \
        'static struct quirk_entry quirk_acer_predator_v4 = {' \
        'static struct quirk_entry quirk_acer_predator_ph315_54 = {
	.turbo = 1,
	.cpu_fans = 1,
	.gpu_fans = 1,
	.predator_v4 = 1,
};

static struct quirk_entry quirk_acer_predator_v4 = {'
      substituteInPlace acer-wmi.c --replace-fail \
        '		.ident = "Acer Predator PH315-53",' \
        '		.ident = "Acer Predator PH315-54",
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "Acer"),
			DMI_MATCH(DMI_PRODUCT_NAME, "Predator PH315-54"),
		},
		.driver_data = &quirk_acer_predator_ph315_54,
	},
	{
		.callback = dmi_matched,
		.ident = "Acer Predator PH315-53",'
      echo 'obj-m := acer-wmi.o' > Kbuild
    '';

    buildPhase = ''
      make -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build \
        M=$PWD ARCH=${pkgs.stdenv.hostPlatform.linuxArch} modules
    '';

    installPhase = ''
      install -Dm444 acer-wmi.ko \
        $out/lib/modules/${kernel.modDirVersion}/updates/acer-wmi.ko
    '';
  };
in {
  boot.extraModulePackages = [ acer-wmi ];

  # Switch to Acer's "performance" (Turbo) profile while a game runs.
  dotfiles.gamemode.start = [ "${ppd} set performance" ];
  dotfiles.gamemode.end = [ "${ppd} set balanced" ];

  # Bazzite's signed acer_wmi supports Predator Sense v4 behind this option.
  specialisation.eac.configuration.boot.extraModprobeConfig = ''
    options acer_wmi predator_v4=1
  '';
}
