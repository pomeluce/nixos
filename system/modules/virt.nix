{
  config,
  lib,
  pkgs,
  ...
}:
let
  mo = config.mo;
  gpuLookup =
    if mo.system.virt.kvm-gpu-ids != [ ] then
      lib.concatMapStringsSep "\n" (
        id: "    lspci -Dnn -d ${lib.escapeShellArg id} 2>/dev/null || true"
      ) mo.system.virt.kvm-gpu-ids
    else
      "    lspci -Dnn 2>/dev/null | grep -i 'NVIDIA' || true";

  kvmGpuHook = pkgs.writeShellApplication {
    name = "kvm-gpu-hook";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.kmod
      pkgs.pciutils
      pkgs.psmisc
      pkgs.util-linux
    ];
    text = ''
      ACTION="''${2:-}"
      case "$ACTION" in
      prepare | release) ;;
      *) exit 0 ;;
      esac

      # Only unbind host GPU drivers for guests that attach a PCI hostdev.
      XML="$(cat || true)"
      if ! printf '%s' "$XML" | grep -q '<hostdev[^>]*type=.pci.'; then
        exit 0
      fi

      mapfile -t DEV_LIST < <({
      ${gpuLookup}
      } | awk '{print $1}' | sort -u)

      if [ ''${#DEV_LIST[@]} -eq 0 ]; then
        exit 0
      fi

      log() { logger -t kvm-gpu-hook "$*"; }

      to_vfio() {
        log "prepare: switching to vfio-pci for: ''${DEV_LIST[*]}"
        fuser -k -9 /dev/nvidia* >/dev/null 2>&1 || true
        sleep 1
        modprobe -r nvidia_drm nvidia_modeset nvidia_uvm nvidia 2>/dev/null || true
        for d in "''${DEV_LIST[@]}"; do
          if [ -L "/sys/bus/pci/devices/$d/driver" ]; then
            drv="$(basename "$(readlink -f "/sys/bus/pci/devices/$d/driver")")"
            if [ -n "$drv" ]; then
              printf '%s\n' "$d" >"/sys/bus/pci/drivers/$drv/unbind" 2>/dev/null || true
            fi
          fi
        done
        modprobe vfio-pci 2>/dev/null || true
        for d in "''${DEV_LIST[@]}"; do
          printf '%s\n' "vfio-pci" >"/sys/bus/pci/devices/$d/driver_override" 2>/dev/null || true
          printf '%s\n' "$d" >"/sys/bus/pci/drivers_probe" 2>/dev/null || true
        done
        sleep 1
        log "prepare done"
      }

      to_nvidia() {
        log "release: restoring default drivers for: ''${DEV_LIST[*]}"
        for d in "''${DEV_LIST[@]}"; do
          printf '%s\n' "$d" >"/sys/bus/pci/drivers/vfio-pci/unbind" 2>/dev/null || true
          printf '\n' >"/sys/bus/pci/devices/$d/driver_override" 2>/dev/null || true
          printf '%s\n' "$d" >"/sys/bus/pci/drivers_probe" 2>/dev/null || true
        done
        modprobe nvidia 2>/dev/null || true
        modprobe snd_hda_intel 2>/dev/null || true
        log "release done"
      }

      case "$ACTION" in
      prepare) to_vfio ;;
      release) to_nvidia ;;
      esac
    '';
  };
in
{
  /*
    https://www.cactily.me/2025/07/30/%E6%98%BE%E5%8D%A1%E7%9B%B4%E9%80%9A%E6%96%B9%E6%A1%88
    https://lostattractor.net/archives/nixos-gpu-vfio-passthrough

    热切换方案: nvidia 驱动正常加载并初始化 GPU BAR, VM 启动前由
    libvirt hook 将 GPU 从 nvidia 切换到 vfio-pci, VM 关闭后切回.
    这样 VM 不运行时 NVIDIA 仍可被宿主机使用.
    详细文档参见 docs/passthrough.md
  */

  config = lib.mkIf mo.system.virt.enable {
    networking.firewall.trustedInterfaces = [
      "virbr0"
      "vnet0"
    ];

    # iommu enabled
    boot = {
      kernelParams = [
        "${mo.system.virt.kvm-cpu-type}_iommu=on"
        "video=efifb:off"
      ];
      extraModprobeConfig = ''
        options kvm_${mo.system.virt.kvm-cpu-type} nested=1
      '';
    };

    # virtualisation
    programs.virt-manager.enable = true;
    virtualisation = {
      libvirtd = {
        enable = true;
        qemu = {
          package = pkgs.qemu_kvm;
          runAsRoot = true;
          swtpm.enable = true;
        };
      };
      # usb redirection for virtual machines
      spiceUSBRedirection.enable = true;
    };
    services.spice-vdagentd.enable = true;

    # Looking Glass (画面回传) + virtiofsd (VirtIO-FS 文件共享守护进程)
    environment.systemPackages = [
      pkgs.looking-glass-client
      pkgs.virtiofsd
    ];

    # /dev/shm/looking-glass 由 tmpfiles 创建 ($USER:libvirtd 权限),
    # VM 启动时 QEMU 会按 shmem 配置的大小使用它.
    systemd.tmpfiles.rules = [
      "f /dev/shm/looking-glass 0660 ${mo.username} libvirtd -"
    ];

    # libvirt QEMU hook: VM 启动前将 NVIDIA GPU 切换给 vfio-pci,
    # VM 关闭后切回 nvidia 驱动 (热切换). 详见 docs/passthrough.md
    environment.etc."libvirt/hooks/qemu".source = lib.getExe kvmGpuHook;
  };
}
