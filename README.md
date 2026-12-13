## 联想小新Pad Pro GT 13 Linux方案
### 适配情况
| 子系统 | 状态 | 说明 |
|---|---|---|
| 启动 / 双系统 | ✅ | 共享分区，a/b槽启动，使用`fastboot`切换槽位 |
| WiFi | ✅ | 千兆网络下测速 |
| UFS | ✅ | - |
| 显示 / 面板 | ✅ | 60/90/120/144Hz刷新率正常，背光可调节 |
| 音频（四扬声器+双麦克风） | ✅ | 扬声器可独立发声 |
| 触控 | ✅ | 触摸、手写笔正常 |
| 摄像头（前摄+后摄） | ✅ | 使用硬件ISP+软件3A/时域去噪(GPU加速)。可使用`zhiyu-cam run`兼容旧应用程序(YUYV/NV12可用) |
| 视频硬件加速 | ✅ | VA-API与V4L2-M2M两种模型，浏览器可硬件解码 |
| JPEG加速 | ✅ | 借助`qcom-jenc`实现MJPEG/JPEG加速 |
| 蓝牙 | ✅ | 可借助`pipewire`实现`A2DP SNK`/`HFP HF`(车机音频)功能 |
| 电源 / 电池 | ✅ | 测试充电峰值40W |
| 磁吸皮套 | ✅ | 由`sensord`提供服务 |
| 磁吸键盘 | ✅ | (用户反馈)工作正常 |
| USB | ✅ | 10Gbps测试通过，可在`host`/`device`下工作 |
| DP输出 | ✅ | 最大链路速率约32.4Gbps，音频输出可用 |
| 挂起 / 恢复 | ⚠️ | `s2idle`正常；`deep`下偶发自动唤醒 |
| GPU | ⚠️ | 开发期偶发GPU hang,等上游修复(近期未复现) |
| RTC | ⚠️ | 可读写和定时唤醒，但冷启动后日期有偏移 |
| 传感器 | ⚠️ | 用户态实现，未接入IIO子系统。`sensord`向D-Bus提供环境光和屏幕方向、旋转声道 |
| 手写笔 | ⚠️ | 手写笔可实现基础功能（定位、压感、倾斜、电量）（适配AP501U），二代笔未测试。仅60/120Hz刷新率下可使用 |
| 手电筒 | ⚠️ | 可手动写`sysfs`打开，未测试用户层软件 |
### 食用方法
以下镜像和安装步骤适用于 Debian、Arch Linux Port（AArch64）、Fedora 和 Void。软件包和 Nix 二进制缓存
在 [linux-zhiyu-pkgs](https://github.com/PickaxeHit/linux-zhiyu-pkgs) 发布。
也可使用 [GitLab 软件源和 Nix 缓存镜像](https://gitlab.com/PickaxeHit/linux-zhiyu-pkgs)。
NixOS 请使用同一次 [Rootfs Builder 构建](https://github.com/PickaxeHit/linux-zhiyu-rootfs-builder)
中的 rootfs 和四张配套镜像。

1. 请先解锁Bootloader  
2. 底包基于ZUXOS 2.0.10.252，请自行提取底包或首先刷入该ROM（或基于该底包的ROM），并同步AB槽
   * 可以使用bootloader刷入的：bluetooth, boot, cpucp, cpucp_dtb, dsp, dtbo, featenabler, init_boot, modem, multiimgqti, pdp, pvmfw, qweslicstore, recovery, shrm, soccp_dcd, soccp_debug, spuservice, uefi, vbmeta, vbmeta_system, vendor_boot
   * 只能使用root或者EDL刷入的：abl, aop, aop_config, devcfg, hyp, imagefv, keymaster, multiimgoem, qupfw, pdp_cdb, tz, uefisecapp, xbl, xbl_config
   * 由于线刷包只会写入A槽，请务必确保这些分区有实际内容，否则将会在切槽后陷入EDL模式！
3. 前往 [Releases](https://github.com/PickaxeHit/linux-zhiyu/releases) 下载最新分区镜像

   公共部分：
   * [vendor_boot.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/vendor_boot.img)
   * [init_boot.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/init_boot.img)

   发行版相关：
   * 不指定主 LSM（默认，如 ArchLinux）：[boot.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/boot.img) + [vbmeta.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/vbmeta.img)
   * 启用 SELinux，RedHat 系（如 Fedora）：[boot-selinux.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/boot-selinux.img) + [vbmeta-selinux.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/vbmeta-selinux.img)
   * 启用 AppArmor，Debian 系（如 Ubuntu）：[boot-apparmor.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/boot-apparmor.img) + [vbmeta-apparmor.img](https://github.com/PickaxeHit/linux-zhiyu/releases/download/zhiyu-images/vbmeta-apparmor.img)
4. 前往 [Rootfs Builder](https://github.com/PickaxeHit/linux-zhiyu-rootfs-builder) 并启用 Actions。使用新包仓构建时，当前可用的配置在 [Rootfs Builder 测试仓](https://github.com/PickaxeHit/linux-zhiyu-rootfs-builder-test)。
5. 在自己的rootfs仓库下，根据自己的偏好与设置，在Action中触发一次构建  
6. 下载构建好的rootfs，并解压到设备中，内容物为.tar.xz后缀。请自行核对hash  
7. 使用具有root权限的终端，在/data/下创建linux子目录。完整路径为/data/linux/  
8. 将rootfs以root身份解压至/data/linux下，并检查/data/linux/sbin/init是否存在（有可能多一级或少一级，此时需要删除整个linux目录并从第7步开始）。
   * 非SELinux: `tar -xJvf /path/to/rootfs.tar.xz -C /data/linux`
   * 启用SELinux: `tar -xJvf /path/to/rootfs.tar.xz -C /data/linux --numeric-owner --same-owner --same-permissions --xattrs --xattrs-include='security.*'`
9. 刷入第3步下载的四个镜像至未使用的槽位（可使用`adb shell getprop ro.boot.slot_suffix`检查当前槽位）  
10. 重启至该槽位
### 注意事项
1. 请先自行备份所有关键分区并确保自己有救砖条件，在刷入和执行前先自行检查镜像内容
2. 共享分区方案为实验性可能会导致分区出错，不保证android端不出现数据损坏、无法开机等现象。可自行评估风险与可用性
3. linux端具有root权限，具有读写任意分区（以及RPMB区块）的能力，谨防恶意软件与误操作
4. \[实验性\]使用[QSlotGuard](https://github.com/PickaxeHit/QSlotGuard)完成标记启动成功，同时可以使用`qsg -s`切换至另一个槽位(加入`-w`参数后执行写入)
5. 若使用过程中出现严重问题请及时反馈

### 参考项目
https://github.com/yzddmr6/xiaomipad-8pro-mainline

https://github.com/KunBuFenZi/progt13-ubuntu

https://github.com/duppjuzo/tb378fc-ubuntu
