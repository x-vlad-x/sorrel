# FuriPhone FLX1s+ (FuriOS 14.0 "forky") – raw hardware / driver-stack audit

Date: 2026-11-28. Read-only survey performed over SSH from a workstation.
All commands ran unprivileged as the default phone user. `sudo -n true` reported that a password is required,
so root-only data was not read. Nothing was installed, modified or written on the
phone (one Python probe script was piped via stdin and never stored on the device).

---

## Key findings

**(a) GPU driver.** The GPU is driven by the **proprietary ARM Mali blob through libhybris**, not Mesa Panfrost.
- Kernel: in-tree ARM "kbase" driver (`/dev/mali0`, 0666; `CONFIG_MTK_GPU_VERSION="mali valhall r32p1"`; sysfs `gpuinfo: Mali-G68 4 cores r1p1 0x9204`; `/sys/kernel/debug/mali0/*`). There is **no Panfrost kernel driver** and `/dev/dri/card0` is `mediatek-drm` (display only, no render node, no `/dev/dri/renderD*`).
- Userspace: `/android/vendor/lib64/egl/libGLES_mali.so` (38 MB, string `1.4 Valhall-"r32p1-01eac0"`), loaded via `libEGL_libhybris.so.0` / `libGLESv2_libhybris.so.2` (libhybris 0.0.5.53, Android-10 "q" linker). The compositor `phoc` runs with `WLR_BACKENDS=hwcomposer,libinput`, `EGL_PLATFORM=hwcomposer`, and its memory map contains `libGLES_mali.so`, `eglplatform_hwcomposer.so`, `libhwc2.so`, `libgralloc.so` and Android `composer@2.1 / mapper@4.0 / allocator@4.0` HALs. All clients get `__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json` and `EGL_PLATFORM=wayland` system-wide (`/etc/profile.d/zz-furios.sh`), so Firefox's EGL/GLES comes from the Mali blob via hybris.
- Mesa 26.1.6 is installed (`libEGL_mesa.so.0`, `libgallium-26.1.6-1.so`, `panfrost_dri.so`, `mediatek_dri.so`, `libgbm.so.1`, `libvulkan_panfrost.so` + ICD) but is **not usable for the Mali** (no Panfrost kernel driver, no render node); it could only give software rendering (llvmpipe/`kms_swrast`).
- **Vulkan**: `/usr/lib/aarch64-linux-gnu/libvulkan.so.1 -> libvulkan.so.1.99.999 -> libvulkan.so.1.2.183` is the **libhybris Vulkan wrapper** (NEEDED only `libhybris-common.so.1`), shadowing the real Khronos loader `libvulkan.so.1.4.357`. Vendor side: `/vendor/lib64/hw/vulkan.mali.so` (10 KB shim) and `vulkan.mt6877.so`. No `vulkaninfo` to verify; Vulkan should be treated as unverified/experimental.
- **GLES version** could not be queried (`eglinfo`/`es2_info` absent); Mali-G68 r32p1 blob normally exposes OpenGL ES 3.2.

**(b) V4L2 video decoder.** `/dev/video1` = **`mtk-vcodec-dec`** (DT `mediatek,mt6877-vcodec-dec`, `1602f000.vdec`, `CONFIG_VIDEO_MEDIATEK_VCODEC=y` + `CONFIG_VIDEO_MEDIATEK_VCU=y`, firmware/VCU at `/dev/vcu`, root-only 0600), `/dev/video2` = `mtk-vcodec-enc`. Both are **stateful V4L2 mem2mem (VIDEO_M2M_MPLANE)** devices, group `video` + ACL `user:<user>:rw-`, so **usable from Linux userspace by the user**.
- Decoder OUTPUT formats: H264, H265, HEIF, MPG2, MPG4, H263, VP80, VP90, WVC1 (no AV1). CAPTURE formats: NV12, YV12 and 17 MediaTek proprietary block/compressed formats (MM21, MT21, M21S, MT2T, …).
- Encoder: NV12/NM12/YUV420/RGB in → H264, H265, HEIF, MPG4, H263 out.
- GStreamer 1.28.7 `video4linux2` plugin auto-registered `v4l2h264dec`, `v4l2vp8dec`, `v4l2vp9dec`, `v4l2mpeg2dec`, `v4l2mpeg4dec`, `v4l2h263dec`, `v4l2h264enc`, … (rank primary+1) with DMABuf caps `NV12:0x0b00000000000001` (MTK tiled modifier), `NV12_16L32S`, YV12, NV12. FFmpeg 9.0.2 exposes `h264_v4l2m2m`, `hevc_v4l2m2m`, `vp8_v4l2m2m`, `vp9_v4l2m2m`, `mpeg2/4_v4l2m2m` decoders and `h264/hevc_v4l2m2m` encoders. No VA-API driver for this hardware (`*_drv_video.so` only for d3d12/nouveau/r600/radeonsi/virtio; `vainfo` absent).
- `/dev/video3` (`mtk-jpeg-enc`) exists in sysfs but has no device node. `/dev/video0` = camera `dpe`, `/dev/video4..7` = `v4l2loopback` fed by `droidcam2v4l2` (Android camera bridge).

**(c) Android HAL / libhybris / container.** **Present and actively used for graphics.** An Android 12L (`android-system-gsi-32`, `andromeda-system-33/vendor-33`) container runs under LXC (`lxc@android.service`, `/var/lib/lxc/android`, rootfs `/android`, `/vendor`, `/system`), with `servicemanager`, `vndservicemanager`, `allocator@1.0/4.0`, `composer@2.3-service` (hwcomposer.mt6877), `camerahalserver`, `mediaswcodec`, `netd`. `android-service@hwcomposer.service` is active. phoc composes **via hwcomposer (HWC2.3) + gralloc**, not via DRM/KMS. Binder devices (`/dev/binderfs/{binder,hwbinder,vndbinder,anbox-*}`) are world-rw. For media: `gstreamer1.0-droid` provides `droidvdec` (H264/VP8/VP9/MPEG4/MPEG2/H263 → `DroidMediaQueueBuffer`), `droidvenc`, `droidadec`, `droidcamsrc`, `droideglsink`, which use Android Codec2 (`libcodec2_mtk_vdec.so`, `libcodec2_mtk_venc.so` in `/vendor/lib64`). Waydroid is not installed (`furios-quirks-waydroid` is a quirks package only). No `/usr/libexec/droid-hybris`.

**(d) DMA-BUF heaps / ION.** **No `/dev/dma_heap`** (kernel 4.19, `CONFIG_DMABUF_HEAPS` absent). **ION is present**: `CONFIG_ION=y`, `CONFIG_MTK_ION=y`, `/dev/ion` world-rw (0666), heaps: `ion_system_heap`, `ion_mm_heap`, `ion_mm_heap_for_camera`, `ion_carveout_heap`, `ion_sec_heap*`. DMA-BUF core + `CONFIG_SYNC_FILE=y`; `/sys/kernel/debug/dma_buf/bufinfo` is readable and shows Mali-attached buffers. Gralloc buffers (hybris) are the only way to get GPU-importable DMA-BUFs through the blob; `libgbm` is Mesa's and has no Mali backend.

**(e) CPU topology.** MT6877 Dimensity 900, 8 cores, 2 clusters, HMP:
- `policy0`: CPU0–5 **Cortex-A55** (part 0xd05 r2p0), capacity 273, 500–2000 MHz (16 OPPs: 500,650,740,900,980,1053,1150,1260,1310,1407,1503,1600,1703,1800,1903,2000), governor `schedutil`.
- `policy6`: CPU6–7 **Cortex-A78** (part 0xd41 r1p0; device tree says `arm,cortex-a76` but MIDR is A78), capacity 1024, 650–2400 MHz (16 OPPs: 650,740,910,1040,1140,1300,1430,1540,1660,1800,1900,2000,2150,2240,2320,2400), governor `schedutil`.
- `topology/cluster_id` not exposed (4.19); `physical_package_id` 0 vs 1 distinguishes clusters. Features: fp asimd aes pmull sha1 sha2 crc32 atomics fphp asimdhp asimdrdm lrcpc dcpop asimddp (no SVE, no i8mm, no bf16). `CONFIG_ENERGY_MODEL=y`, `CONFIG_UCLAMP_TASK(_GROUP)=y`, `CONFIG_SCHED_TUNE=y`, cgroup v2 with `schedtune` dir. No devfreq devices in `/sys/class/devfreq` (GPU DVFS via MTK `gpufreq` procfs, root-only).

**(f) Display.** Panel `TRULY_FT8756_VDO` on DSI, **720×1600 @ 90 Hz** (`wlr-randr`: `HWCOMPOSER-1 720x1600 px, 90.000000 Hz (current)`, physical 63×129 mm), compositor **scale 1.742188** (fractional, set at runtime by phosh; `/etc/phosh/phoc.ini` static config says `scale = 2` for `HWCOMPOSER-1`/`DSI-1`). GNOME `scaling-factor` 0, `text-scaling-factor` 1.0. Effective logical size ≈ 413×918. DRM connector `card0-DSI-1` reports the same single mode `720x1600` but is not what phoc uses. Default Firefox frame rate prefs from `mobile-config-firefox-furios` force `layout.frame_rate 0`, `gfx.display.max-frame-rate 120`, `layers.offmainthreadcomposition.frame-rate 120`.

**(g) Surprising / notable.**
- The Debian **`libvulkan.so.1` symlink points to the hybris wrapper (1.2.183)**, not the Khronos loader, system-wide.
- **Both** `libEGL_mesa.so.0` and `libEGL_libhybris.so.0` are mapped in phoc (glvnd loads both ICDs); Mesa Panfrost cannot work without a Panfrost KMD.
- Zswap-less **zram of 12 GB (1.5× RAM) with zstd**, `swappiness=100`, `vfs_cache_pressure=200`, `overcommit_memory=1`, `page-cluster=0`, THP `always`, `max_map_count=65530` (Firefox default sandbox/JIT is fine but low for many processes).
- System was under memory pressure during the audit (5.0 GiB used, 3.2 GiB swap in use, load 4.4) with several large user applications resident.
- Debian Firefox **151.0.4** and Chromium 154 are installed; FuriOS ships `mobile-config-firefox-furios` with very aggressive gfx prefs (`gfx.webrender.compositor.force-enabled`, `gfx.canvas.accelerated.force-enabled`, `webgl.force-enabled`, `layers.gpu-process.enabled`, `gfx.webrender.program-binary-disk`, `gfx.work-around-driver-bugs false`, `layers.force-shmem-tiles`, `gfx.webrender.fallback.software false`). No `media.*` hw-decode prefs are set (no `media.ffmpeg.vaapi.enabled`, no v4l2 wiring) → video decoding in Firefox today is pure software (`libmozavcodec`, dav1d, libvpx).
- Kernel is a MediaTek Android 4.19 downstream (`4.19.325-furiphone-radon`, clang 12.0.5, `CONFIG_SECURITY_SELINUX=y`, `ramoops`, `nokaslr` on the cmdline, `CONFIG_KALLSYMS_ALL=y`, `CONFIG_PERF_EVENTS=y`, `CONFIG_BPF_JIT_ALWAYS_ON=y`, HZ=250, PREEMPT).
- `firmware_class.path=/vendor/firmware`; Android `apex` runtime bionic libs are mapped into phoc.
- Toolchain: glibc 2.43, gcc 16.2, systemd 259/260.1 (FuriOS build); essentially Debian forky/unstable with FuriOS overlays, plus the firefoxpwa packagecloud repository and user-added third-party repositories (not relevant).
- No `v4l2-ctl`, `media-ctl`, `eglinfo`, `vulkaninfo`, `perf`, `strace`, `gdb`, `drm_info`, `zramctl`, `swapon`, `getcap` on the device; `python3`, `gcc`, `ffmpeg`, `gst-launch-1.0`, `wlr-randr`, `upower`, `strings/readelf/objdump` are present.

### Could not determine (and why)
- GPU frequency table / current GPU clock: `/proc/gpufreq/*` is root-only (no passwordless sudo). No devfreq node for the GPU.
- EGL/GLES version string, extension list, Vulkan device properties: `eglinfo`, `es2_info`, `vulkaninfo`, `glxinfo` not installed; not run to avoid installing anything.
- Android `build.prop` contents (`/vendor/build.prop`, `/system/build.prop` grep returned nothing – not readable or different layout).
- Whether Firefox actually gets a GPU process / WebRender HW on this stack: Firefox was not running. The legacy profile dir `~/.mozilla/firefox` does not exist; this Firefox build keeps profiles in the XDG location `~/.config/mozilla/firefox` (see the Firefox audit).
- Codec2/OMX HAL versions and `media_codecs.xml` capabilities (inside container, not read).
- `/dev/vcu` and `/dev/mtk_mdp`, `/dev/MTK_SMI`, camera nodes are root-only (0600): MDP (scaler/color converter) is not accessible from userspace without the Android HAL.
- ION heap sizes/usage (`/sys/kernel/debug/ion/heaps/*` content not read, root-only in practice).
- hwcomposer refresh-rate switching capability (whether 60 Hz mode exists): only one mode `720x1600@90` is reported.
- `lru_gen` (MGLRU) absent on 4.19; `zramctl`/`swapon` unavailable (used sysfs instead).

---

## 1. Kernel

```
$ uname -a
Linux device 4.19.325-furiphone-radon #1 SMP PREEMPT FuriOS 14.0 Wed Oct 28 21:50:26 UTC 2026 aarch64 GNU/Linux

$ cat /proc/version
Linux version 4.19.325-furiphone-radon (root@b50bcfb649d5) (Android (7284624, based on r416183b) clang version 12.0.5
(https://android.googlesource.com/toolchain/llvm-project c935d99d7cf2016289302412d708641d52d2f7ee), LLD 12.0.5) #1 SMP PREEMPT FuriOS 14.0 Wed Oct 28 21:50:26 UTC 2026

$ cat /proc/cmdline   (serial number omitted)
root=/dev/ram vmalloc=496M slub_max_order=0 slub_debug=O console=tty0 console=ttyS0,921600n1 root=/dev/ram vmalloc=400M
swiotlb=noforce firmware_class.path=/vendor/firmware ramoops.mem_address=0x48090000 ramoops.mem_size=0xe0000
ramoops.pmsg_size=0x10000 ramoops.console_size=0x40000 androidboot.boot_devices=11270000.ufshci bootopt=64S3,32N2,64N2
root=/dev/ram androidboot.slot_suffix=_a androidboot.slot=a androidboot.verifiedbootstate=green androidboot.force_normal_boot=1
nokaslr furiboot.serialno=<serial> androidboot.bootreason=reboot gpt=1

$ ls -la /proc/config.gz
-r--r--r-- 1 root root 44167 /proc/config.gz     (readable)
```

Selected `zcat /proc/config.gz` entries:

```
CONFIG_DRM=y  CONFIG_DRM_MEDIATEK=y  CONFIG_DRM_MEDIATEK_HDMI=y  CONFIG_DRM_MIPI_DSI=y  CONFIG_DRM_KMS_HELPER=y
CONFIG_DRM_FBDEV_EMULATION=y  CONFIG_DRM_GEM_CMA_HELPER=y  CONFIG_DRM_PANEL_TRULY_FT8756_VDO=y  CONFIG_DRM_EVDI=m
CONFIG_MTK_GPU_SUPPORT=y  CONFIG_MTK_GPU_VERSION="mali valhall r32p1"  CONFIG_MTK_GPU_COMMON_DVFS_SUPPORT=y
(no CONFIG_MALI_* / CONFIG_DRM_PANFROST symbols)
CONFIG_MEDIA_SUPPORT=y  CONFIG_MEDIA_CONTROLLER=y  CONFIG_VIDEO_V4L2=y  CONFIG_VIDEO_V4L2_SUBDEV_API=y
CONFIG_V4L_MEM2MEM_DRIVERS=y  CONFIG_VIDEO_MEDIATEK_VCODEC=y  CONFIG_VIDEO_MEDIATEK_VCU=y  CONFIG_VIDEO_MEDIATEK_JPEG=y
CONFIG_MTK_VPU_SUPPORT=y  CONFIG_MTK_CCU=y  CONFIG_MTK_CAMERA_ISP=y  CONFIG_MTK_CMDQ=y  CONFIG_MTK_SMI=y  CONFIG_MTK_SMI_EXT=y
CONFIG_ION=y  CONFIG_MTK_ION=y  (no CONFIG_DMABUF_HEAPS)  CONFIG_SYNC_FILE=y  CONFIG_ASHMEM=y
CONFIG_ANDROID_BINDER_IPC=y  CONFIG_ANDROID_BINDERFS=y
CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder,anbox-binder,anbox-hwbinder,anbox-vndbinder"
CONFIG_IOMMU_API=y  CONFIG_IOMMU_SUPPORT=y  CONFIG_IOMMU_DMA=y  CONFIG_IOMMU_IO_PGTABLE_ARMV7S=y
CONFIG_MTK_IOMMU_V2=y  CONFIG_MTK_IOMMU_PGTABLE_EXT=34
CONFIG_CPU_FREQ=y  CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y  CONFIG_CPU_FREQ_GOV_{PERFORMANCE,POWERSAVE,USERSPACE,ONDEMAND,SCHEDUTIL}=y
CONFIG_CPU_FREQ_STAT=y  CONFIG_CPU_FREQ_TIMES=y  CONFIG_MTK_CPU_FREQ=y
CONFIG_ENERGY_MODEL=y  CONFIG_SCHED_MC=y  CONFIG_UCLAMP_TASK=y  CONFIG_UCLAMP_BUCKETS_COUNT=5  CONFIG_UCLAMP_TASK_GROUP=y
CONFIG_SCHED_TUNE=y  CONFIG_MTK_SCHED_EXTENSION=y  CONFIG_MTK_SCHED_BIG_TASK_MIGRATE=y  CONFIG_MTK_SCHED_CPU_PREFER=y
CONFIG_PM_DEVFREQ=y  CONFIG_DEVFREQ_GOV_SIMPLE_ONDEMAND=y
CONFIG_THERMAL=y  CONFIG_THERMAL_OF=y  CONFIG_MTK_THERMAL=y
CONFIG_PREEMPT=y  CONFIG_HZ=250  CONFIG_PSI=y  CONFIG_CGROUPS=y  CONFIG_MEMCG=y  CONFIG_MEMCG_SWAP=y  CONFIG_CGROUP_SCHED=y
CONFIG_TRANSPARENT_HUGEPAGE=y  CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS=y
CONFIG_ZRAM=y  CONFIG_ZRAM_WRITEBACK=y  CONFIG_ZSMALLOC=y  CONFIG_SWAP=y
CONFIG_CMA=y  CONFIG_DMA_CMA=y  CONFIG_CMA_SIZE_MBYTES=64  CONFIG_CMA_AREAS=7
CONFIG_ARM64_VA_BITS=39  CONFIG_ARM64_PAGE_SHIFT=12
CONFIG_KALLSYMS=y  CONFIG_KALLSYMS_ALL=y  CONFIG_PERF_EVENTS=y  CONFIG_BPF_SYSCALL=y  CONFIG_BPF_JIT_ALWAYS_ON=y  CONFIG_DEBUG_FS=y
CONFIG_SECURITY_SELINUX=y  CONFIG_SECURITY_SELINUX_BOOTPARAM_VALUE=1
CONFIG_LCM_WIDTH="720"  CONFIG_LCM_HEIGHT="1600"  CONFIG_MTK_LCM_PHYSICAL_ROTATION="0"
CONFIG_FB=y (fbdev emulation)
```

```
$ lsmod
v4l2loopback 61440 3 ; gpio_keys ; joydev ; nft_fib_inet nft_fib_ipv6 nft_fib_ipv4 nft_ct nft_fib nf_tables
(everything graphics/media related is built-in)

$ ls /lib/modules/
4.19.325-furiphone-radon   (kernel/ modules.alias ... modules.order)

$ cat /proc/device-tree/model          → MT6877
$ /proc/device-tree/compatible        → furilabs,flx1s  mediatek,MT6877
$ ls /proc/device-tree | wc -l         → 541 top-level nodes
```

Relevant device-tree nodes (compatible):

```
mali@13000000            mediatek,mali arm,mali-valhall
gpufreq                  mediatek,gpufreq ; eemgpu_fsm@1100b000 mediatek,eemgpu_fsm
vdec@16000000            mediatek,mt6877-vcodec-dec     vcu@16000000 mediatek-vcu
vdec@16020000/1602d000/1602e000/1602f000/16030000  mediatek,vdec ; vdec_gcon@16010000 mediatek,vdec_gcon
venc@17000000            mediatek,mt6877-vcodec-enc ; venc@17020000 mediatek,venc ; venc_gcon@17000000
jpgenc@17030000          mediatek,jpgenc
dsi@14013000             mediatek,dsi0 mediatek,mt6877-dsi (status okay) ; dsi_te
dispsys_config@14000000 + disp_ovl0/ovl0_2l/ovl1_2l, disp_rdma0, disp_wdma0, disp_rsz0, disp_color0, disp_ccorr0/1, disp_aal0,
  disp_gamma0, disp_dither0, disp_postmask0, disp_dsc_wrap, disp_spr0, disp_cm0, disp_ufbc_wdma, disp_mutex, disp_pwm0
mdpsys_config@1f000000 (syscon) + mdp_rdma0/1, mdp_rsz0/1, mdp_wrot0/1, mdp_tdshp0/1, mdp_aal0/1, mdp_hdr0, mdp_color0, mdp_mutex
iommu                    mediatek,ion ; pseudo_m4u-vpu-* mediatek,mt-pseudo_m4u-port
smi_common@14002000, smi_larb0..20, *_smi_*_sub_common
vpu_core0@19030000, vpu_core1 (APU/NPU), apusys_*
cpus: cpu@000..005 arm,cortex-a55 ; cpu@100,101 arm,cortex-a76 ; cpu-map cluster0(core0-5) cluster1(core0-1)
reserved-memory: ion-carveout-heap, mblock-17-framebuffer, mblock-18-vpu_binary, mblock-8-tee-secmem, zone-movable-cma-memory,
  ssmr-reserved-cma_memory, consys/gps/wifi reserve, md_mem_usage x5, SCP/SSPM/MCUPM/DPM/SPM/ATF reserves ...
```

## 2. Device nodes

```
$ ls -la /dev/dri /dev/dri/by-path
crw-rw----+ 1 root video 226,0 card0            (no renderD128!)
by-path/platform-14000000.dispsys_config-card -> ../card0
$ cat /sys/class/drm/card0/device/uevent → DRIVER=mediatek-drm OF_NAME=dispsys_config
$ ls /sys/class/drm → card0 card0-DSI-1 card0-Writeback-1 card0-Writeback-2 version
$ cat /sys/class/drm/version → drm 1.1.0 20060810

crw-rw-rw-  root root 10,61  /dev/mali0
crw-rw-rw-  root root 10,63  /dev/ion
crw-rw-rw-  root root 10,53  /dev/ashmem
/dev/binder -> /dev/binderfs/binder ; /dev/hwbinder -> binderfs/hwbinder ; /dev/vndbinder -> binderfs/vndbinder
/dev/binderfs: binder hwbinder vndbinder (0666 root) ; anbox-binder anbox-hwbinder anbox-vndbinder (0666 <user>:<user>) ; binder-control 0600
crw-------  root root 495,0  /dev/vcu
crw-------  root root 247,0  /dev/mtk_mdp ; 252,0 /dev/MTK_SMI ; 10,57 /dev/mdp_sync
crw-------  camera-dip camera-dpe camera-fdvt camera-isp camera-mfb camera-rsc camera-wpe ccu kd_camera_hw
crw-rw----+ root video 81,0..7  /dev/video0 video1 video2 video4 video5 video6 video7   (no /dev/video3, no /dev/media*)
crw-r--r--  /dev/kmsg
/dev/graphics/fb0 -> ../fb0 ; /dev/fb0
/dev/dma_heap: does not exist
/dev/apusys /dev/apusys_reviser /dev/edma /dev/flashlight /dev/cpu_dma_latency

$ getfacl /dev/video1 → user::rw- user:<user>:rw- group::rw- (video) other::---

/sys/class/video4linux:
video0 name=dpe-vid             driver=camera-dpe
video1 name=mtk-vcodec-dec      driver=mtk-vcodec-dec   (of_node compatible mediatek,mt6877-vcodec-dec, 1602f000.vdec, has iommu/iommu_group)
video2 name=mtk-vcodec-enc      driver=mtk-vcodec-enc   (17020000.venc)
video3 name=mtk-jpeg-enc        driver=mtk-jpeg         (no /dev node)
video4 name=Dummy video device  v4l2loopback
video5 "Back Camera" / video6 "Front Camera" / video7 "Back Camera 2"   (v4l2loopback, fed by droidcam2v4l2)

/sys/class/misc: alarm apusys ashmem ... gz_kree hw_random ion kvm loop-control mali0 mcupm mddp mdp_sync memory_bandwidth mmp
  network_latency network_throughput rfkill scp sspm tun uhid uinput usip v4l2loopback vhci watchdog wlan
/sys/class/devfreq: (empty)
/sys/class/graphics: fb0
/sys/kernel/debug: listable (apusys asoc auxadc ... displowpower dma_buf ged ion m4u mali0 mtk_dpinfo mtkfb mtkfb_debug mtk_iommu ...)
/sys/kernel/debug/mali0: ctx dvfs_utilization gpu_memory instrumentation job_fault protected_debug_mode quirks_* regs_history reset serialize_jobs
/sys/kernel/debug/ion/heaps: ion_system_heap ion_mm_heap ion_mm_heap_for_camera ion_carveout_heap ion_sec_heap ion_sec_heap_2d_fr
  ion_sec_heap_happ ion_sec_heap_protected ion_sec_heap_sdsp ion_sec_heap_wfd (+ *_shrink)
/sys/kernel/debug/dma_buf/bufinfo: readable; "Attached Devices: 13000000.mali"
```

V4L2 probe (python ioctl QUERYCAP/ENUM_FMT; v4l2-ctl not installed):

```
/dev/video1: driver=mtk-vcodec-dec card='platform:mt6877' version=4.19.255
  capabilities: VIDEO_M2M_MPLANE DEVICE_CAPS ; device_caps: VIDEO_M2M_MPLANE
  OUTPUT_MPLANE (9): H264 H265 HEIF MPG2 MPG4 H263 VP80 VP90 WVC1   (all COMPRESSED)
  CAPTURE_MPLANE (19): M21S M2CS MTSR MTST MCSR MCST MACS MJSR MJST JCSR JCST MM21 MT21 MT2R MT2T MTCR MTCT  (MediaTek block formats)
                       YV12 (Planar YVU 4:2:0)  NV12 (Y/CbCr 4:2:0)
/dev/video2: driver=mtk-vcodec-enc  VIDEO_M2M_MPLANE
  OUTPUT_MPLANE (14): NM12 NM21 YM12 YM21 YU12 YV12 NV12 NV21 BGR3 RGB3 AR24 BA24 BGR4 RGB4
  CAPTURE_MPLANE (5): H264 H265 HEIF MPG4 H263
/dev/video0: driver=dpe VIDEO_CAPTURE STREAMING (camera DPE, no formats)
/dev/video4: v4l2 loopback 'Dummy video device' VIDEO_CAPTURE|VIDEO_OUTPUT|STREAMING, 56 RGB/YUV formats
```

`ffmpeg -f v4l2 -list_formats all -i /dev/video1` → "Not a video capture device" (expected for an M2M node).

## 3. GPU userspace

```
$ ls /usr/lib/aarch64-linux-gnu | grep -iE "egl|gles|gbm|vulkan|mali|drm|mesa|hybris|android|gralloc|hwc|wayland"
libEGL.so.1.1.0 (glvnd)  libEGL_mesa.so.0.0.0  libEGL_libhybris.so.0.0.0
libGLESv2.so.2.1.0 (glvnd) libGLESv2_libhybris.so.2.0.0  libGLESv1_CM.so.1.2.0  libGLESv1_CM_libhybris.so.1.0.1  libGLX_mesa.so.0
libgbm.so.1.0.0 (Mesa)  gbm/  libdrm.so.2.134.0  libdrm_amdgpu.so.1.134.0  libglesshadercache.so
libhybris-common.so.1.0.0  libhybris-eglplatformcommon.so.1  libhybris-hwcomposerwindow.so.1  libhybris-platformcommon.so.1
libhybris-vulkanplatformcommon.so.1  libhybris_ics.so  libhybris/{eglplatform_fbdev,eglplatform_hwcomposer,eglplatform_null,
  eglplatform_wayland,vulkanplatform_null,vulkanplatform_wayland}.so  libhybris/linker/{mm,n,o,q}.so
libgralloc.so.1.0.0  libhwc2.so.1.0.0  libandroid-properties.so.1  libcamera-hybris.so.1  libOpenCL_libhybris.so.1
libvulkan.so -> libvulkan.so.1 -> libvulkan.so.1.99.999 -> libvulkan.so.1.2.183 (hybris wrapper, NEEDED libhybris-common.so.1)
libvulkan.so.1.4.357 (Khronos loader, not the default symlink target)
libvulkan_{asahi,broadcom,freedreno,gfxstream,intel,lvp,nouveau,panfrost,powervr_mesa,radeon,virtio}.so  libVkLayer_MESA_*.so
libva-drm.so.2.2400.0  libva-wayland.so.2  libgstwayland-1.0.so.0  libwayland-{client,cursor,egl,server}.so (1.26)
Qt5/Qt6 EglFS/Wayland libs

$ ls /usr/lib/aarch64-linux-gnu/dri
libdril_dri.so (133 KB) + ~40 *_dri.so symlinks incl. panfrost_dri.so panthor_dri.so mediatek_dri.so mali-dp_dri.so kms_swrast_dri.so
libgallium-26.1.6-1.so (50 MB) ; *_drv_video.so only: d3d12 nouveau r600 radeonsi virtio_gpu  (no Mali/MTK VA driver)

$ /usr/share/glvnd/egl_vendor.d: 10_libhybris.json → libEGL_libhybris.so.0 ; 50_mesa.json → libEGL_mesa.so.0
$ /usr/share/vulkan/icd.d: asahi broadcom freedreno gfxstream intel lvp nouveau panfrost powervr_mesa radeon virtio (Mesa 26.1.6, api 1.3/1.4.354)
$ /etc/vulkan/icd.d: empty

$ readelf -d libEGL_libhybris.so.0 NEEDED: libhybris-common.so.1 libstdc++.so.6 libgcc_s.so.1 libc.so.6
$ strings /vendor/lib64/egl/libGLES_mali.so | grep ... :
  1.4 Valhall-"r32p1-01eac0"   "Mali-G68 MC%d"  "ARM Limited"  "Mali-specific SPIR-V to LLVM IR customization"  (38,012,416 bytes, dated 2025-11-24)
$ /vendor/lib64/hw/vulkan.mali.so (10 KB shim), vulkan.mt6877.so ; /vendor/lib64/egl: libGLES_mali.so libGLES_meow.so libMEOW_*.so
```

phoc (`/proc/<pid>/maps`) graphics libraries actually in use:

```
/usr/lib/aarch64-linux-gnu/libwlroots.so.12  libEGL.so.1.1.0  libEGL_libhybris.so.0.0.0  libEGL_mesa.so.0.0.0  libgbm.so.1.0.0
libGLESv2.so.2.1.0  libGLESv2_libhybris.so.2.0.0  libGLESv1_CM_libhybris.so.1.0.1  libgralloc.so.1.0.0  libhwc2.so.1.0.0
libhybris-common.so.1.0.0  libhybris-eglplatformcommon.so  libhybris/eglplatform_hwcomposer.so  libhybris-hwcomposerwindow.so
libhybris/linker/q.so  libvulkan.so.1.2.183  libdrm.so.2.134.0
/android/vendor/lib64/egl/libGLES_mali.so  /android/vendor/lib64/libdrm.so  libgralloc_extra.so libgralloc_metadata.so libgralloctypes_mtk.so
/android/system/lib64/libEGL.so libGLESv2.so libGLESv1_CM.so libhwc2_compat_layer.so libgralloctypes.so
/android/system/lib64/android.hardware.graphics.{composer@2.1,mapper@2.0..4.0,allocator@2.0..4.0,bufferqueue@1.0/2.0,common@1.x}.so
/android/apex/com.android.runtime/lib64/bionic/{libc,libm,libdl,libdl_android}.so  libbinder.so libbinder_ndk.so libcutils.so ...
```
phosh maps: `libGLESv2.so.2.1.0`, `libwayland-egl.so.1`, `libdrm.so.2`, `libglesshadercache.so`, GTK3.

Android container paths and services:

```
/android (rootfs: acct apex bin ... system vendor)  /vendor (bin build.prop etc firmware lib lib64 odm odm_dlkm vendor_dlkm)  /system
/var/lib/lxc/android/{android-rootfs.img,config,pre-start.sh,rootfs}
lxc config: lxc.arch=armhf, lxc.init.cmd=/init, lxc.namespace.keep=net user, apparmor unconfined, binds /dev/binderfs,
  /dev/__properties__, /dev/socket, /android/data, /mnt, /apex, /odm, /vendor_dlkm
/usr/lib/droid-system-overlay  /usr/lib/droid-vendor-overlay  (no /usr/libexec/droid-hybris)

systemctl list-units (filtered):
android-service@hwcomposer.service   active exited   (ExecStart=/usr/lib/halium-wrappers/android-service.sh hwcomposer start;
                                                      ANDROID_SERVICE="(vendor.hwcomposer-.*|vendor.qti.hardware.display.composer)")
lxc@android.service active running ; lxc.service ; lxc-net.service ; lxc-monitord.service
andromeda-container.service ; andromeda-notification-server ; andromeda-statechange-server (andromeda = Android app runtime 2.0.3)
droidcam2v4l2.service active ; bluebinder.service ; mtk-wifi-manager ; ofono ; phosh.service
Android-side processes visible from host: servicemanager, vndservicemanager, allocator@1.0-s, allocator@4.0-s, composer@2.3-se,
  camera_service, camerahalserver, mediaswcodec, netd@1.1-service, netdagent ; kernel threads mtk-vcodec-dec / mtk-vcodec-enc
```

Relevant packages (`dpkg -l`, trimmed):

```
libhybris 0.0.5.53-1+furios2+git20260822  libhybris-common1  libhybris-vulkan  libhybris-utils  libhardware2  libmedia1  libandroid-properties1
adaptation-hybris-{api32,api32-phone,common,phone,phosh} 52+git20260924
android-system-gsi-32 12.1.0+r47.20251027  andromeda 2.0.3  andromeda-system-33 / andromeda-vendor-33 16+git20250826  andromedafs
android-base-files, android-base-passwd, android-vibrator-hal, bluebinder, droidcam2v4l2 1.4.0, halium-wrappers 23
furios-phosh-{full,minimal,phone} 134  furios-quirks-hybris-gl 130  furios-quirks-wayland 130  furios-quirks-waydroid 130
flatpak-hybris, flatpak-extension-gl-hybris 0.0.5.53, flatpak-extension-gl-hybris-furios-workarounds, -tls-padding
libegl-mesa0 / libgbm1 / libgl1-mesa-dri / libglx-mesa0 26.1.6-1 ; libegl1/libgles2/libglvnd0 1.7.0-3 ; libdrm2 2.4.134-3
gstreamer1.0-{droid 0.20221003,plugins-base,good,bad(+furios0),ugly,libav,gl,pipewire,tools} 1.28.7 ; gstreamer1.0-pwcompat
ffmpeg 7:9.0.2-1 (libavcodec63) + libavcodec62 (8.1.2) ; libpipewire-0.3-0t64 1.6.9 ; liblxc1t64 7.0.0
firefox 151.0.4-1 ; firefoxpwa 2.20.1 ; mobile-config-firefox-furios 5.4.0-1+furios0 ; webext-ublock-origin-firefox 1.67.0
chromium 154.0.8037.57-1 ; epiphany-browser-data 51.0 ; libjavascriptcoregtk-6.0-1 2.52.6
libphosh-0.45-0 0.58.0+furios0 ; gnome-shell 51.0 (+furios1) ; libmutter-51-0 ; feedbackd 0.8.9 ; grim 1.5.0
```

## 4. Video codec stack

```
$ gst-inspect-1.0 | grep (video codec related)
video4linux2: v4l2h263dec v4l2h263enc v4l2h264dec v4l2h264enc v4l2mpeg2dec v4l2mpeg4dec v4l2mpeg4enc v4l2vp8dec v4l2vp9dec v4l2src v4l2sink v4l2deviceprovider
  (auto-registered because /dev/video1/2 probed as M2M; no v4l2h265dec registered by this gst build)
droid: droidadec droidaenc droidcamsrc droideglsink droidvdec droidvenc droidvideotexturesink   (libgstdroid.so 1.0.0)
libav: avdec_h264 avdec_h265 avdec_h266 ...  aom: av1dec av1enc  de265: libde265dec  (dav1d element not listed in grep)

$ gst-inspect-1.0 v4l2h264dec
  Rank primary + 1 (257)
  sink: video/x-h264 stream-format=byte-stream
  src : video/x-raw(memory:DMABuf) format=DMA_DRM drm-format={ NV12:0x0b00000000000001, YV12, NV12 } width/height [1,32768]
        video/x-raw format={ NV12_16L32S, YV12, NV12 }
  props: capture-io-mode device device-fd device-name extra-controls output-io-mode
$ gst-inspect-1.0 v4l2vp9dec  → same caps
$ gst-inspect-1.0 droidvdec
  sink: video/mpeg(4,2) video/x-h264 stream-format=avc video/x-h263 video/x-vp8 video/x-vp9
  src : video/x-raw(memory:DroidMediaQueueBuffer) {NV12_64Z32,YV12,NV16,NV12,NV21,YUY2,RGBA,RGBx,RGB,RGB16,BGRA,ENCODED} ; video/x-raw I420

$ ffmpeg -version → ffmpeg 9.0.2-1, gcc 16, --enable-libdrm --enable-vulkan(…) --enable-libdav1d --enable-libaom --enable-libvpx --enable-libx264/x265 --enable-opencl --enable-opengl --enable-libplacebo
$ ffmpeg -hwaccels → vdpau cuda vaapi drm opencl vulkan
$ ffmpeg -decoders (filtered)
  h264_v4l2m2m hevc_v4l2m2m vp8_v4l2m2m vp9_v4l2m2m mpeg1/2/4_v4l2m2m h263_v4l2m2m vc1_v4l2m2m ; sw: h264 hevc vp9 av1 libdav1d libaom-av1 libvpx-vp9
$ ffmpeg -encoders → h264_v4l2m2m hevc_v4l2m2m vp8_v4l2m2m mpeg4_v4l2m2m h263_v4l2m2m ; *_vaapi, *_vulkan (no usable backend here)
$ vainfo → not installed ; no *_drv_video for MTK
codec-ish libs under /usr/lib*: only libcodec2.so.1.2 (the audio codec2, unrelated)
/vendor/lib64: libcodec2_mtk_vdec.so libcodec2_mtk_venc.so libcodec2_mtk_c2store.so libcodec2_hidl@1.0/1.1/1.2.so libcodec2_vndk.so
  libcodec2_soft_mtk_*dec.so libMtkOmxCore.so libstagefrighthw.so libvcodec_oal.so libvcodecdrv_header_stub.so libvpu.so libvpu5.so
  libGLES_mali.so libGLES_mt6877.so libgralloc_extra.so libgralloc_metadata.so libgralloctypes_mtk.so libhwc2on1adapter.so
  android.hardware.media.c2@1.0..1.2.so ; hw/: hwcomposer.mt6877.so gralloc.default.so android.hardware.graphics.{allocator,mapper}@4.0-impl-mediatek.so
  vulkan.mali.so vulkan.mt6877.so ; power.default.so thermal_hal.so vendor.mediatek.hardware.{pq@2.15,mtkpower@1.2,mms@1.6}-impl.so
/system/lib64: libcodec2_soft_{avc,hevc,vp8,vp9,av1dec_gav1,mpeg2,mpeg4,h263}dec.so libcodec2_client.so libstagefright*.so libmedia_omx.so
  libhwui.so libEGL.so libGLESv2/v3.so libvulkan.so libhwc2_compat_layer.so
/sys/bus/platform/drivers: mtk-vcodec-dec (1602f000.vdec) mtk-vcodec-enc (17020000.venc) mtk_vcu (16000000.vcu) mtk-jpeg mtk_mdp
  mediatek-drm mediatek-disp-* mtk-dsi mtk-iommu-v2 mtk-smi-common mtk-smi-larb ion-drv mali mtk_cmdq_mbox mtk_mdla ...
```

## 5. CPU / power / thermal / memory tuning

```
policy0: related=0 1 2 3 4 5 gov=schedutil min=500000 max=2000000 cur=500000  avail_govs: ondemand userspace powersave performance schedutil
  freqs: 2000000 1903000 1800000 1703000 1600000 1503000 1407000 1310000 1260000 1150000 1053000 980000 900000 740000 650000 500000
policy6: related=6 7     gov=schedutil min=650000 max=2400000 cur=2400000
  freqs: 2400000 2320000 2240000 2150000 2000000 1900000 1800000 1660000 1540000 1430000 1300000 1140000 1040000 910000 740000 650000
topology: cpu0-5 core=0..5 pkg=0 cap=273 ; cpu6-7 core=0,1 pkg=1 cap=1024 ; cluster_id not exposed
lscpu: Cortex-A55 r2p0 x6 (500–2000 MHz) ; Cortex-A78 r1p0 x2 (650–2400 MHz) ; BogoMIPS 26
/proc/cpuinfo Features: fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm lrcpc dcpop asimddp
  implementer 0x41 ; part 0xd05 x6 (variant 0x2) ; part 0xd41 x2 (variant 0x1)

thermal zones (type temp m°C): mtktsbattery 24800 ; mtktscpu 32598 ; mtktspmic 25797 ; mtktswmt 30000 ; mtktscharger 30000 ; battery 24800
  mtktsbtsnrpa 0 ; mtktspa -127000 ; tzimgs0..12 -127000 (unpopulated)
cooling devices: mtk-cl-shutdown01/02, mtk-cl-kshutdown01..03, cpu11..cpu33 (all cur=0/1), mtktscpu-sysrst, mtktsbuck-sysrst
/sys/class/devfreq: empty
Mali sysfs /sys/devices/platform/13000000.mali: gpuinfo "Mali-G68 4 cores r1p1 0x9204" ; dvfs_period 100 ; pm_poweroff "400000 25 0" ;
  power_policy [coarse_demand] always_on ; core_mask JS0/JS1 0x50005 ; files: dma_buf_gpu_mem total_gpu_mem mem_pool_* js_timeouts ...
/proc/gpufreq: gpufreq_opp_dump gpufreq_var_dump gpufreq_limit_table ... → "Permission denied" (root only)

THP: enabled [always] madvise never ; defrag [madvise] ; shmem_enabled [never]
/sys/kernel/mm/lru_gen: absent
zram0: comp_algorithm lzo lz4 [zstd] ; disksize 12040273920 (11.2 GiB) ; mm_stat 3413442560 541689624 565637120 0 565682176 315313 18736 14443
  (3.4 GB stored → 542 MB compressed; ~6.3:1)
free -h: Mem 7.5Gi total, 5.0Gi used, 249Mi free, 2.8Gi buff/cache, 2.5Gi available ; Swap 11Gi total, 3.2Gi used
/proc/meminfo: MemTotal 7853476 kB MemFree 256224 MemAvailable 2580300 Cached 2383800 Active 3043536 Inactive 2353256
vm: swappiness=100 overcommit_memory=1 overcommit_ratio=100 min_free_kbytes=73728 watermark_scale_factor=100 page-cluster=0
    vfs_cache_pressure=200 dirty_ratio=20 max_map_count=65530
cgroup: cgroup2fs ; controllers dir has schedtune, lxc.monitor.android, lxc.payload.android, system.slice, user.slice
systemd 259 (260.1-1+furios0)
/proc/pressure/cpu:    some avg10=0.19 avg60=0.10 avg300=0.15
/proc/pressure/io:     some avg10=0.38 avg60=0.28 ; full avg10=0.38 avg60=0.26
/proc/pressure/memory: some avg10=0.00 avg60=0.00 avg300=0.05 ; full avg300=0.02
uptime: up 18:35, load average 4.37 4.40 4.39
```

## 6. Display / Wayland

```
processes: phoc (parent 1) ; phosh ; Xwayland ; pipewire x2 ; feedbackd ; phosh-thumbnail ; andromeda x3 (root) ;
  lxc-start / lxc-monitord (root) ; droidcam2v4l2 (root) ; android-vibrator ; no firefox running
phoc cmdline: /usr/bin/phoc -S -C /etc/phosh/phoc.ini -E gnome-session --session=phosh
phoc env: EGL_PLATFORM=hwcomposer  WLR_BACKENDS=hwcomposer,libinput  WLR_HWC_SKIP_VERSION_CHECK=1  XDG_SESSION_TYPE=wayland
  XDG_CURRENT_DESKTOP=Phosh:GNOME  XDG_RUNTIME_DIR=/run/user/<uid>  XDG_VTNR=7  PLYMOUTH_FORCE_SCALE=1
phosh env: WAYLAND_DISPLAY=wayland-0  EGL_PLATFORM=wayland  __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json
  GDK_GL=gles  MOZ_ENABLE_WAYLAND=1  MOZ_CRASHREPORTER_DISABLE=1  QT_QPA_PLATFORM=wayland  ELECTRON_OZONE_PLATFORM_HINT=wayland
  QT_SCALE_FACTOR_ROUNDING_POLICY=Round  QT_WAYLAND_DISABLE_WINDOWDECORATION=1
phoc --version → Phoc 0.44.0 - Phone compositor
/etc/phosh/phoc.ini: [output:DSI-1] scale=2 ; [output:HWCOMPOSER-1] scale=2 ; [output:Virtual-1] 720x1440 scale=2 ; X11-1/WL-1 360x720 scale=1
/usr/share/phosh/phoc.ini: [output:HWCOMPOSER-1] scale=3 ; HEADLESS-1 720x1440 scale=2
/sys/class/drm/card0-DSI-1: modes 720x1600 ; status connected ; enabled
/sys/class/graphics/fb0: modes U:720x1600p-0 ; virtual_size 736,4800
$ wlr-randr
HWCOMPOSER-1 "Unknown"  Make: hwcomposer  Model: hwcomposer  Physical size: 63x129 mm  Enabled: yes
  Modes: 720x1600 px, 90.000000 Hz (current)  Position: 0,0  Transform: normal  Scale: 1.742188  Adaptive Sync: disabled
gsettings org.gnome.desktop.interface scaling-factor → uint32 0 ; text-scaling-factor → 1.0
~/.config/monitors.xml: absent
/run/user/<uid>: wayland-0 pipewire-0 pulse bus dconf andromeda-clipboard-sync ...
/etc/profile.d/zz-furios.sh: EGL_PLATFORM=wayland COGL_DISABLE_MAPBUFFERRANGE=true GDK_GL=gles WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1
  __EGL_VENDOR_LIBRARY_FILENAMES=.../10_libhybris.json GST_GL_API=gles2 GSK_RENDERER=gl MOZ_CRASHREPORTER_DISABLE=1 QTWEBENGINE_CHROMIUM_FLAGS="--disable-gpu"
/etc/profile.d/zz-wayland.sh: QT_QPA_PLATFORM=wayland MOZ_ENABLE_WAYLAND=1 ELECTRON_OZONE_PLATFORM_HINT=wayland QT_QUICK_CONTROLS_MOBILE=true ...
```

Firefox system configuration found (relevant to Furifox):

```
/usr/bin/firefox: ELF aarch64 (Debian firefox 151.0.4) ; /usr/lib/firefox: libgkcodecs.so libmozavcodec.so libmozavutil.so libmozsandbox.so glxtest ...
/usr/share/applications/firefox.desktop Exec=/usr/lib/firefox/firefox %u
/usr/lib/firefox/defaults/pref/mobile-config-prefs.js (mobile-config-firefox-furios 5.4.0): general.config.filename=mobile-config-autoconfig.js ;
  browser.uidensity 2 ; webgl.force-enabled true ; webgl.msaa-samples 0 ; webgl.power-preference-override 2 ; webgl.out-of-process.async-present true
  gfx.webrender.all/enabled/force-enabled true ; gfx.webrender.compositor + .force-enabled true ; gfx.webrender.fallback.software false
  gfx.webrender.multithreading true ; gfx.webrender.precache-shaders true ; gfx.webrender.program-binary-disk true ; gfx.webrender.max-shared-surface-size 2048
  gfx.webrender.batched-texture-uploads true ; gfx.webrender.enable-subpixel-aa false ; gfx.webrender.wait-gpu-finished.disabled true
  gfx.canvas.accelerated.force-enabled true ; gfx.canvas.accelerated.max-surface-size 2048 ; gfx.work-around-driver-bugs false
  layers.gpu-process.enabled true ; layers.gpu-process.max_restarts 64 ; layers.force-shmem-tiles true ; layers.offmainthreadcomposition.frame-rate 120
  gfx.display.max-frame-rate 120 ; layout.frame_rate 0 ; layout.css.stylo-threads 4 ; dom.maxHardwareConcurrency 16
  media.video-queue.default-size 3 ; media.video-queue.send-to-compositor-size 1 ; browser.tabs.unloadOnLowMemory true ; dom.ipc.processPrelaunch.lowmem_mb 1024
  widget.wayland.vsync.keep-firing-at-idle true ; network.http.speculative-parallel-limit 0 ; apz.one_touch_pinch.enabled true
  (no media.ffmpeg.vaapi.enabled / media.hardware-video-decoding.* / v4l2 prefs)
/etc/firefox/firefox.js: media.gmp-gmpopenh264.enabled false ; datareporting off ; checkDefaultBrowser false
/usr/lib/firefox/distribution/policies.json (from mobile-config-firefox-furios): DisableTelemetry, DisableFirefoxStudies, DisablePocket,
  NoDefaultBookmarks, default search DuckDuckGo, FirefoxHome trimmed
~/.mozilla/firefox: does not exist (profiles live in ~/.config/mozilla/firefox)
/etc/chromium.d/default-flags: --enable-gpu-rasterization --no-default-browser-check --disable-pings --media-router=0 (+ --disable-dev-shm-usage when /dev/shm < 3.8 GB)
```

## 7. Memory & process snapshot

```
$ ps -eo pid,ppid,rss,comm --sort=-rss   (summary; personal applications omitted)
phosh ~260 MB ; phoc ~140 MB ; xdg-desktop-portal ~160 MB ; Xwayland ~55 MB ; fwupd ~55 MB ;
evolution data-server helpers ~50-60 MB each ; several user applications (a JVM process, WebKit-based apps) ~100-750 MB each
free -h / vm settings: see section 5.
```

## 8. Tool availability / toolchain / apt

```
present: gst-launch-1.0 gst-inspect-1.0 ffmpeg ffprobe upower wlr-randr python3 gcc apt-cache strings readelf objdump
absent : v4l2-ctl media-ctl gst-device-monitor-1.0 vainfo eglinfo es2_info es2gears_wayland vulkaninfo glxinfo perf strace ltrace gdb lldb
         htop powertop weston-info wayland-info drm_info modetest clang zramctl getcap
dpkg --print-architecture → arm64 ; glibc: ldd (Debian GLIBC 2.43-6) 2.43 ; gcc (Debian 16.2.0-3) 16.2.0 ; systemd 259 (260.1-1+furios0)

apt sources:
  /etc/apt/sources.list.d/debian.sources: https://debian.furios.io/ forky, forky-updates (main contrib non-free non-free-firmware), unstable (main)
  furilabs.sources: https://production.repo.furios.io/ forky main ; furilabs-sync.sources: https://sync.furios.io/ forky main
  phone.sources: http://furilabs-systemd.repo.furios.io/forky-systemd-262/ forky main ; firefoxpwa.list: packagecloud.io/filips/FirefoxPWA
apt-cache policy priorities: lxc.furios.io 1004 ; furilabs-systemd 1003 ; production.repo.furios.io 1003 (origin "Droidian") ;
  firefoxpwa (packagecloud) 500 ; user-added third-party repositories 500 (not relevant)
```

## 9. Battery / power

```
$ upower -d (battery)
  state discharging ; energy 7.16 Wh ; energy-full 16.66 Wh ; energy-full-design 1.66584 Wh (bogus/units bug) ; energy-rate 0.844 W ;
  voltage 3.812 V ; percentage 43% ; capacity 100% ; technology lithium-ion ; time to empty 8.5 h
$ /sys/class/power_supply: ac battery charger usb
battery/uevent: STATUS=Discharging HEALTH=Good TECHNOLOGY=Li-ion CYCLE_COUNT=27 CAPACITY=43 CURRENT_NOW=-592300 CURRENT_AVG=-252200
  VOLTAGE_NOW=3812000 CHARGE_FULL=4370000 CHARGE_COUNTER=1879100 TEMP=248 CAPACITY_LEVEL=Normal CHARGE_FULL_DESIGN=437000 (10x off vs CHARGE_FULL)
```

---

## Appendix: method notes
- All commands executed non-interactively over SSH (`BatchMode=yes`, `ConnectTimeout=10`), bounded with `head`/`timeout`.
- V4L2 format enumeration used a small Python ioctl script (`VIDIOC_QUERYCAP`, `VIDIOC_ENUM_FMT`) piped over SSH stdin; no streaming, no buffers allocated, nothing written on the device.
- No Firefox profile data, cookies or passwords were read. Chromium `/etc/chromium.d/apikeys` content was deliberately omitted from this report.
