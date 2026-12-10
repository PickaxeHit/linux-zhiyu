# SPDX-License-Identifier: BSD-3-Clause
# Zhiyu TB378FC topology with the container/subgraph properties taken from the
# GRAPH_OPEN payload captured out of the stock Android HAL:
#   subgraph : perf_mode=2, direction=2, scenario=0xffffffff
#   container: capability=0x0b001001, graph_pos=4 (GLOBAL_DEV), stack=0x1000,
#              proc_domain=2, heap_id=1, parent=0xffffffff
include(`audioreach/audioreach.m4')
include(`audioreach/stream-subgraph.m4')
include(`audioreach/device-subgraph.m4')
include(`util/route.m4')
include(`util/mixer.m4')
include(`audioreach/tokens.m4')

define(`TDM_SYNC_SRC', `1') dnl
define(`TDM_DATA_OUT_ENABLE', `1') dnl
define(`TDM_SLOT_MASK', `0xF') dnl
define(`TDM_NSLOTS', `4') dnl
define(`TDM_SLOT_WIDTH', `32') dnl
define(`TDM_SYNC_MODE', `0') dnl
define(`TDM_INVERT_SYNC', `0') dnl
dnl AW882XX 4PA TDM reference config uses 1 BCK cycle of data delay and
dnl short-sync-bit mode; the PA's ACF is tuned for exactly that.
dnl The AW882xx ACF sets I2SCTRL1.I2SMD = 1 (MSB justified): the MSB is
dnl valid on the first BCK of the frame, i.e. no data delay.
define(`TDM_DATA_DELAY', `0') dnl
dnl The four AW882xx PAs hang off the second TDM data line (gpio124 / SD1).
dnl Driving SD0 leaves the clock running but no data reaches the amps, and
dnl enabling both lanes makes GRAPH_START fail on this firmware.
define(`TDM_ACTIVE_LANE', `2') dnl

dnl Stream sub-graph carries the AudioReach volume module so the mixer control
dnl maps to PARAM_ID_VOL_CTRL_MASTER_GAIN in the DSP (Android's stream volume).
STREAM_SG_PCM_ADD(piano/subgraph-stream-vol-playback.m4, FRONTEND_DAI_MULTIMEDIA1,
    `S32_LE', 48000, 48000, 1, 4,
    0x00004001, 0x00004001, 0x00006001, `110000')

dnl Single-graph layout: the device sub-graph (a STREAM-position container, as in
dnl upstream linux-msm) joins the frontend graph, which is what the vendor ADSP
dnl expects - one GRAPH_OPEN/GRAPH_START covering stream + device.
define(`FORCE_DEVICE_GRAPH_ID', `0') dnl
DEVICE_SG_ADD(piano/subgraph-device-tdm-playback.m4, `Secondary TDM0', SECONDARY_TDM_RX_0,
    `S32_LE', 48000, 48000, 4, 4,
    LPAIF_INTF_TYPE_LPAIF, 1, 0, DATA_FORMAT_FIXED_POINT,
    0x00004005, 0x00004005, 0x00006050, `SECONDARY_TDM_RX_0')

STREAM_DEVICE_PLAYBACK_MIXER(SECONDARY_TDM_RX_0, ``SECONDARY_TDM_RX_0'', ``MultiMedia1'')
STREAM_DEVICE_PLAYBACK_ROUTE(SECONDARY_TDM_RX_0, ``SECONDARY_TDM_RX_0 Audio Mixer'', ``MultiMedia1, stream0.logger1'')

dnl ---------------------------------------------------------------------------
dnl MultiMedia3 captures the built-in stereo microphones and the headset mic
dnl on the WCD9395 via the TX macro. UCM splits the four PCM channels.
dnl ---------------------------------------------------------------------------
dnl Single graph, exactly like the TDM playback device above: the vendor's
dnl capture use case (ACDB graph key 25) is ONE GRAPH_OPEN payload that carries
dnl the stream sub-graph and the codec-DMA device sub-graph together, and the
dnl cross-sub-graph connection (splitter -> stream logger) is then a link
dnl inside that graph.  With the device sub-graph in a graph of its own (id
dnl 120) the DSP accepts both GRAPH_OPENs and both GRAPH_STARTs but never moves
dnl a frame, because the connection names a module (the stream logger) that
dnl does not exist yet when the device graph is opened first.
define(`FORCE_DEVICE_GRAPH_ID', `FRONTEND_DAI_MULTIMEDIA3')dnl
DEVICE_SG_ADD(piano/subgraph-device-codec-dma-capture.m4, `TX_CODEC_DMA_TX_3', TX_CODEC_DMA_TX_3,
    `S16_LE', 48000, 48000, 4, 4,
    LPAIF_INTF_TYPE_RXTX, CODEC_INTF_IDX_TX3, 0, DATA_FORMAT_FIXED_POINT,
    0x00004008, 0x00004008, 0x00006080)

STREAM_SG_PCM_ADD(audioreach/subgraph-stream-capture.m4, FRONTEND_DAI_MULTIMEDIA3,
    `S16_LE', 48000, 48000, 4, 4,
    0x00004003, 0x00004003, 0x00006020, `110000')

STREAM_DEVICE_CAPTURE_MIXER(FRONTEND_DAI_MULTIMEDIA3, ``TX_CODEC_DMA_TX_3'')
dnl "<sink widget>, <mixer control>, <source widget>".  This route is what
dnl makes the FE->BE graph control exist at all: its put() stores the module
dnl connection (device logger -> stream logger) that goes into the backend's
dnl GRAPH_OPEN payload.  An empty control name (as this line used to have)
dnl produces no control and therefore no connection for the DSP.
STREAM_DEVICE_CAPTURE_ROUTE(FRONTEND_DAI_MULTIMEDIA3, ``MultiMedia3 Mixer'', ``TX_CODEC_DMA_TX_3, device120.splitter1'')

dnl Dedicated stereo PCM for passive Type-C headphones. Keep this graph
dnl independent from the tablet speakers and DisplayPort.
STREAM_SG_PCM_ADD(audioreach/subgraph-stream-vol-playback.m4, FRONTEND_DAI_MULTIMEDIA2,
    `S16_LE', 48000, 48000, 2, 2,
    0x00004002, 0x00004002, 0x00006010, `110000')

DEVICE_SG_ADD(audioreach/subgraph-device-codec-dma-playback.m4, `RX_CODEC_DMA_RX_0', FRONTEND_DAI_MULTIMEDIA2,
    `S16_LE', 48000, 48000, 2, 2,
    LPAIF_INTF_TYPE_RXTX, CODEC_INTF_IDX_RX0, 0, DATA_FORMAT_FIXED_POINT,
    0x00004007, 0x00004007, 0x00006070)

STREAM_DEVICE_PLAYBACK_MIXER(FRONTEND_DAI_MULTIMEDIA2, ``RX_CODEC_DMA_RX_0'', ``MultiMedia2'')
STREAM_DEVICE_PLAYBACK_ROUTE(FRONTEND_DAI_MULTIMEDIA2, ``RX_CODEC_DMA_RX_0 Audio Mixer'', ``MultiMedia2, stream1.logger1'')

dnl External DisplayPort PCM. Keep its route separate from the tablet speakers.
STREAM_SG_PCM_ADD(audioreach/subgraph-stream-vol-playback.m4, FRONTEND_DAI_MULTIMEDIA5,
    `S16_LE', 44100, 48000, 2, 2,
    0x00004004, 0x00004004, 0x00006040, `110000')

DEVICE_SG_ADD(audioreach/subgraph-device-display-port-playback.m4, `DISPLAY_PORT_RX_0', DISPLAY_PORT_RX_0,
    `S16_LE', 44100, 48000, 2, 2,
    0, 0, 0, DATA_FORMAT_FIXED_POINT,
    0x00004011, 0x00004011, 0x000060A0, `DISPLAY_PORT_RX_0')

STREAM_DEVICE_PLAYBACK_MIXER(DISPLAY_PORT_RX_0, ``DISPLAY_PORT_RX_0'', ``MultiMedia5'')
STREAM_DEVICE_PLAYBACK_ROUTE(DISPLAY_PORT_RX_0, ``DISPLAY_PORT_RX_0 Audio Mixer'', ``MultiMedia5, stream4.logger1'')
