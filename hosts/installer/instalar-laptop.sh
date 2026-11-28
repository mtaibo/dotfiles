# Installs nixosConfigurations.laptop next to the Windows already on the disk:
# it only uses the free space Windows left (shrink C: from Windows first) and
# never touches a Windows partition.

say() { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\n\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
ask() { local a; read -r -p "$1 " a; printf '%s' "$a"; }

[ "$(id -u)" -eq 0 ] || die "ejecútalo con sudo: sudo instalar-laptop"
[ -d /sys/firmware/efi ] || die "el portátil ha arrancado el USB en modo BIOS/Legacy; arráncalo en modo UEFI."

say "Comprobando la conexión a internet"
until ping -c1 -W3 cache.nixos.org >/dev/null 2>&1; do
  echo "Sin internet. Conéctate al Wi-Fi (se abre nmtui; sal con Esc cuando esté conectado)."
  read -r -p "Pulsa Enter para abrir nmtui… " _
  nmtui || true
done

say "Discos del portátil"
lsblk -d -e 7,11 -o NAME,SIZE,MODEL,TRAN
usb=$(findmnt -n -o SOURCE /iso 2>/dev/null | xargs -r lsblk -n -o PKNAME 2>/dev/null | head -n1 || true)
mapfile -t disks < <(lsblk -d -n -e 7,11 -o NAME,TRAN | awk -v u="$usb" '$2 != "usb" && $1 != u {print $1}')
[ "${#disks[@]}" -gt 0 ] || die "no encuentro ningún disco interno."
disk=${disks[0]}
if [ "${#disks[@]}" -gt 1 ]; then
  disk=$(ask "¿En qué disco está Windows? (${disks[*]}) [${disk}]:") || true
  disk=${disk:-${disks[0]}}
fi
dev=/dev/$disk
[ -b "$dev" ] || die "$dev no existe."
part() { case "$dev" in *[0-9]) echo "${dev}p$1" ;; *) echo "${dev}$1" ;; esac; }

say "Particiones de $dev (Free Space = hueco libre)"
parted -s "$dev" unit GiB print free

[ "$(blkid -s PTTYPE -o value "$dev")" = gpt ] || die "$dev no usa GPT; con Windows 11 en UEFI debería."

esp_type=c12a7328-f81f-11d2-ba4b-00a0c93ec93b
win_esp=$(lsblk -l -n -p -o NAME,PARTTYPE "$dev" | awk -v t="$esp_type" 'tolower($2) == t {print $1; exit}')
[ -n "$win_esp" ] || die "no encuentro la partición EFI de Windows en $dev."
win_esp_uuid=$(blkid -s UUID -o value "$win_esp")

sector=$(blockdev --getss "$dev")
first=$(sgdisk -F "$dev"); last=$(sgdisk -E "$dev")
free_gib=$(( (last - first + 1) * sector / 1024 / 1024 / 1024 ))
echo
echo "Hueco libre más grande: ${free_gib} GiB. Windows arranca de $win_esp."
[ "$free_gib" -ge 40 ] || die "hace falta al menos 40 GiB libres. En Windows: Administración de discos → clic derecho en C: → Reducir volumen."

cat <<EOF

Se va a crear, SOLO en ese hueco libre:
  · una partición EFI de 1 GiB para NixOS (NIXBOOT)
  · una partición ext4 con el resto (${free_gib} GiB) para NixOS
Windows y sus particiones no se tocan.

Antes de seguir, en Windows: BitLocker suspendido (o la clave de recuperación
guardada) e «Inicio rápido» desactivado. Secure Boot desactivado en la BIOS.
EOF
[ "$(ask 'Escribe SI para continuar:')" = SI ] || die "cancelado, no se ha tocado nada."

before=$(sgdisk -p "$dev" | awk '/^ +[0-9]+ /{print $1}' | sort)
say "Creando las particiones"
sgdisk -n 0:0:+1G -t 0:ef00 -c 0:NIXBOOT "$dev"
sgdisk -n 0:0:0 -t 0:8304 -c 0:nixos "$dev"
partprobe "$dev"; udevadm settle
new=$(sgdisk -p "$dev" | awk '/^ +[0-9]+ /{print $1}' | sort | comm -13 <(echo "$before") -)
boot_n=$(sgdisk -p "$dev" | awk '/NIXBOOT$/{print $1}')
root_n=$(echo "$new" | grep -vx "$boot_n")
boot=$(part "$boot_n"); root=$(part "$root_n")
echo "EFI: $boot   raíz: $root"

mkfs.fat -F 32 -n NIXBOOT "$boot"
mkfs.ext4 -F -L nixos "$root"
mount "$root" /mnt
mkdir -p /mnt/boot
mount -o umask=0077 "$boot" /mnt/boot

say "Copiando los dotfiles"
repo=/mnt/home/migueltaibo/dotfiles
mkdir -p /mnt/home/migueltaibo
mkdir -p "$repo"
cp -r /etc/dotfiles/. "$repo"
chmod -R u+w "$repo"
host=$repo/hosts/laptop

nixos-generate-config --root /mnt --show-hardware-config > "$host/hardware-configuration.nix"
cat > "$host/windows.nix" <<EOF
# Written by instalar-laptop: Windows' own EFI partition.
{ ... }: {
  dotfiles.windowsEsp = "/dev/disk/by-uuid/$win_esp_uuid";
}
EOF

# NVIDIA: drivers, and PRIME offload when there is also an integrated GPU.
busid() { local b d f; IFS=':.' read -r _ b d f <<<"$1"; echo "PCI:$((16#$b)):$((16#$d)):$((16#$f))"; }
nvidia=$(lspci -D -n -d 10de::0300; lspci -D -n -d 10de::0302)
nvidia=$(echo "$nvidia" | awk 'NF{print $1; exit}')
if [ -n "$nvidia" ]; then
  intel=$(lspci -D -n -d 8086::0300 | awk '{print $1; exit}')
  amd=$(lspci -D -n -d 1002::0300 | awk '{print $1; exit}')
  {
    echo "# Written by instalar-laptop: the NVIDIA card."
    echo "{ ... }: {"
    echo "  imports = [ ../../modules/nixos/desktop/nvidia.nix ];"
    if [ -n "$intel$amd" ]; then
      echo "  hardware.nvidia.prime = {"
      echo "    offload.enable = true;"
      echo "    offload.enableOffloadCmd = true;"
      echo "    nvidiaBusId = \"$(busid "$nvidia")\";"
      [ -n "$intel" ] && echo "    intelBusId = \"$(busid "$intel")\";"
      [ -n "$amd" ] && echo "    amdgpuBusId = \"$(busid "$amd")\";"
      echo "  };"
    fi
    echo "}"
  } > "$host/gpu.nix"
  echo "NVIDIA detectada; gpu.nix:"; cat "$host/gpu.nix"
fi

say "Claves de Secure Boot (lanzaboote)"
sbctl create-keys
mkdir -p /mnt/var/lib
cp -a /var/lib/sbctl /mnt/var/lib/

# systemd-boot can only start Windows from its own partition.
mkdir -p /mnt/win-esp /mnt/boot/EFI
mount -o ro "$win_esp" /mnt/win-esp
rsync -a /mnt/win-esp/EFI/Microsoft/ /mnt/boot/EFI/Microsoft/
umount /mnt/win-esp; rmdir /mnt/win-esp

say "Instalando NixOS (descarga y compila todo; tarda un buen rato)"
nixos-install --no-root-passwd --flake "path:$repo#laptop"

say "Contraseñas"
for u in migueltaibo pablotaibo; do
  echo "Contraseña de $u:"
  until nixos-enter --root /mnt -c "passwd $u"; do echo "Otra vez:"; done
done

# Back to a real clone of the GitHub repo, with the laptop's own files
# (hardware-configuration.nix, windows.nix, gpu.nix) as new files to commit.
if [ ! -d "$repo/.git" ]; then
  git -C "$repo" init -q -b main
  git -C "$repo" remote add origin https://github.com/mtaibo/dotfiles.git
  if git -C "$repo" fetch -q origin main; then
    git -C "$repo" reset -q origin/main
  fi
fi
chown -R 1000:100 /mnt/home/migueltaibo

say "Listo"
cat <<EOF
Quita el USB y reinicia (reboot). Saldrá el menú con NixOS y Windows 11.

Para volver a activar Secure Boot, ya en NixOS:
  1. En la BIOS, borra las claves de Secure Boot («Setup Mode»).
  2. sudo sbctl enroll-keys --microsoft
  3. En la BIOS, activa Secure Boot. (Después, reanuda BitLocker en Windows.)

Los ficheros propios del portátil están en ~/dotfiles/hosts/laptop
(git status los muestra): haz commit y push para guardarlos.
EOF
