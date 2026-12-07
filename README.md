# LineageOS 24.0 (`vermeer` / 5.15.223) Custom Kernel

GitHub Actions builder for Xiaomi Redmi K70 (`vermeer`) running official **LineageOS 24.0** (`5.15.223-g4c4b5e60e7e9`).

## Features
- Base: [`LineageOS/android_kernel_xiaomi_sm8550`](https://github.com/LineageOS/android_kernel_xiaomi_sm8550) (`lineage-24.0`, `gki_defconfig` + `vendor/kalama_GKI.config` + `vendor/vermeer_GKI.config`)
- Preserves exact `vermagic` (`5.15.223-g4c4b5e60e7e9`) & GKI kABI compatibility with stock `vendor_boot` / `vendor_dlkm` modules
- **DroidSpaces** container support (`001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch` + GKI-safe configs)
- **SukiSU-Nova** (`builtin` branch) + **SUSFS** (`gki-android13-5.15`)
- Outputs ready-to-flash `boot.img` (Header v4, AVB footer for 192 MiB `boot` partition), `AnyKernel3.zip`, `Module.symvers`, and `kernel.config`
