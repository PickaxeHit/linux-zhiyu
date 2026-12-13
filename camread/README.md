# camread (`libzhiyu-camread.so` / `zhiyu-camerad`)

Single-file `LD_PRELOAD` V4L2 bridge + on-demand `media0` router + SM8750 IFE980 hardware 3A/CDAF engine for Lenovo Xiaoxin Pad Pro GT 13 (`zhiyu`).

Enables standard V4L2 applications (Chrome, Tencent Meeting, WeChat, Linux QQ, QRca, OBS, etc.) to use both `ov13b10` (rear) and `gc08a8` (front) cameras directly without `v4l2loopback` or boot-time `media-ctl` scripts.

## Usage

```sh
zhiyu-cam run google-chrome-stable
zhiyu-cam run wechat
zhiyu-cam set rear 1080p 60
zhiyu-cam set front 720p 30
ZHIYU_CAM_SIZE=1080p ZHIYU_CAM_FPS=60 zhiyu-cam run wemeet
```
