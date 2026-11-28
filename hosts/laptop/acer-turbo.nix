# The turbo button on the Acer Predator Helios 300 (PH315-54): the kernel's
# acer-wmi only knows its sibling, the PH315-53, so on this model the button
# does nothing. This builds acer-wmi from the running kernel's own source with
# the PH315-54 added next to the PH315-53 (same two fans, same WMI calls); the
# button then toggles fans at full speed plus the CPU/GPU overclock and its LED.
# Matches what JafarAkhondali/acer-predator-turbo-and-rgb-keyboard-linux-module
# tested on this model.
# Only this one module is compiled, not the whole kernel.
{ config, pkgs, ... }:
let
  kernel = config.boot.kernelPackages.kernel;

  acer-wmi = pkgs.stdenv.mkDerivation {
    pname = "acer-wmi-ph315-54";
    inherit (kernel) version src;
    nativeBuildInputs = kernel.moduleBuildDependencies;

    unpackPhase = ''
      tar xf $src --wildcards '*/drivers/platform/x86/acer-wmi.c' --strip-components=4
    '';

    postPatch = ''
      # Its own quirk: the PH315-53's turbo and fans, plus the Predator Sense
      # v4 calls this model also answers, which give fan speed readings
      # (sensors) and a platform profile power-profiles-daemon can drive.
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

    # "updates" wins over the kernel's own acer-wmi.
    installPhase = ''
      install -Dm444 acer-wmi.ko \
        $out/lib/modules/${kernel.modDirVersion}/updates/acer-wmi.ko
    '';
  };
in {
  boot.extraModulePackages = [ acer-wmi ];
}
