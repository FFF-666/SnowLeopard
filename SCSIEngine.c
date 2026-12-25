// SCSIEngine.c — SnowLeopard (雪豹) native macOS IOKit SCSITaskUserClient burning & verification engine
// Completely bypasses Apple DiscRecording.framework with direct MMC-5 SCSI control.

#include "SCSIEngine.h"

#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <DiskArbitration/DiskArbitration.h>
#include <IOKit/IOBSD.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/scsi/SCSITaskLib.h>
#include <IOKit/scsi/SCSICmds_INQUIRY_Definitions.h>
#include <IOKit/scsi/SCSICmds_REQUEST_SENSE_Defs.h>
#include <IOKit/storage/IOMedia.h>
#include <mach/mach_time.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SECTOR_SIZE 2048
#define MAX_CHUNK_SECTORS 32
#define MAX_CHUNK_BYTES (SECTOR_SIZE * MAX_CHUNK_SECTORS)

static double now_sec(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / (double)tb.denom / 1e9;
}

static uint16_t be16(const uint8_t *p) { return ((uint16_t)p[0] << 8) | p[1]; }
static uint32_t be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static void put_be16(uint8_t *p, uint16_t v) { p[0] = (v >> 8) & 0xFF; p[1] = v & 0xFF; }
static void put_be32(uint8_t *p, uint32_t v) {
    p[0] = (v >> 24) & 0xFF;
    p[1] = (v >> 16) & 0xFF;
    p[2] = (v >> 8) & 0xFF;
    p[3] = v & 0xFF;
}

static void trim_copy(char *dst, size_t dstSz, const char *src, size_t len) {
    while (len > 0 && (src[len - 1] == ' ' || src[len - 1] == '\0')) len--;
    size_t start = 0;
    while (start < len && src[start] == ' ') start++;
    size_t n = len - start;
    if (n >= dstSz) n = dstSz - 1;
    memcpy(dst, src + start, n);
    dst[n] = '\0';
}

static void hex_sha256(const uint8_t digest[CC_SHA256_DIGEST_LENGTH], char out[65]) {
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        out[i * 2] = hex[(digest[i] >> 4) & 0xF];
        out[i * 2 + 1] = hex[digest[i] & 0xF];
    }
    out[64] = '\0';
}

static void fill_sector_pattern(uint8_t *buf, uint32_t lba, uint64_t seed) {
    uint64_t x = seed ^ ((uint64_t)lba * 0x9E3779B97F4A7C15ULL) ^ 0xBF58476D1CE4E5B9ULL;
    uint64_t *w = (uint64_t *)buf;
    for (int i = 0; i < SECTOR_SIZE / 8; i++) {
        x += 0x9E3779B97F4A7C15ULL;
        uint64_t z = x;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        w[i] = z ^ (z >> 31);
    }
}

static const char *profile_name(uint16_t prof, bool *isBD, bool *isDVD, bool *isCD) {
    *isBD = false;
    *isDVD = false;
    *isCD = false;
    switch (prof) {
        case 0x0040: *isBD = true; return "BD-ROM";
        case 0x0041: *isBD = true; return "BD-R SRM";
        case 0x0042: *isBD = true; return "BD-R RRM";
        case 0x0043: *isBD = true; return "BD-RE";
        case 0x0010: *isDVD = true; return "DVD-ROM";
        case 0x0011: *isDVD = true; return "DVD-R";
        case 0x0013:
        case 0x0014: *isDVD = true; return "DVD-RW";
        case 0x0015:
        case 0x0016: *isDVD = true; return "DVD-R DL";
        case 0x001A: *isDVD = true; return "DVD+RW";
        case 0x001B: *isDVD = true; return "DVD+R";
        case 0x002B: *isDVD = true; return "DVD+R DL";
        case 0x0008: *isCD = true; return "CD-ROM";
        case 0x0009: *isCD = true; return "CD-R";
        case 0x000A: *isCD = true; return "CD-RW";
        case 0x0000: return "无光盘";
        default: return "未知光盘";
    }
}

static double speed_base_mbps(bool isBD, bool isDVD) {
    if (isBD) return 4.287;     // 1x BD = 4495.5 kB/s = 4.287 MiB/s
    if (isDVD) return 1.321;    // 1x DVD = 1385 kB/s = 1.321 MiB/s
    return 0.168;               // 1x CD = 176.4 kB/s
}

static uint32_t speed_to_kbps(uint32_t speedX, bool isBD, bool isDVD, const SLDriveInfo *info) {
    if (info && info->speedCount > 0) {
        double baseKbps = isBD ? 4495.5 : (isDVD ? 1385.0 : 176.4);
        uint32_t best = 0;
        double bestDiff = 1e9;
        for (uint32_t i = 0; i < info->speedCount; i++) {
            double x = (double)info->writeSpeedsKbps[i] / baseKbps;
            double diff = (x > (double)speedX) ? (x - (double)speedX) : ((double)speedX - x);
            if (diff < bestDiff) {
                bestDiff = diff;
                best = info->writeSpeedsKbps[i];
            }
        }
        if (best > 0 && bestDiff <= 0.6) return best;
    }
    if (isBD) {
        if (speedX == 2) return 8991;
        if (speedX == 4) return 17982;
        if (speedX == 6) return 26974;
        return speedX * 4496;
    }
    if (isDVD) return speedX * 1385;
    return speedX * 176;
}

typedef struct {
    io_service_t service;
    IOCFPlugInInterface **plugIn;
    MMCDeviceInterface **mmc;
    SCSITaskDeviceInterface **dev;
    SCSITaskInterface **task;
    bool hasExclusive;
    char bsdName[64];
} BDHandle;

typedef struct {
    bool ok;
    IOReturn kr;
    SCSITaskStatus status;
    uint8_t sk, asc, ascq;
    uint64_t transferred;
} SCSIRes;

static void emit_log(SLProgressCallback cb, void *ctx, const char *phase, double frac,
                     uint64_t done, uint64_t total, double curMBps, double avgMBps,
                     double speedX, double maxMs, uint32_t retries, uint32_t errs,
                     const char *fmt, ...) {
    if (!cb) return;
    char msg[512];
    if (fmt) {
        va_list ap;
        va_start(ap, fmt);
        vsnprintf(msg, sizeof(msg), fmt, ap);
        va_end(ap);
        cb(ctx, phase, frac, done, total, curMBps, avgMBps, speedX, maxMs, retries, errs, msg);
    } else {
        cb(ctx, phase, frac, done, total, curMBps, avgMBps, speedX, maxMs, retries, errs, NULL);
    }
}

typedef struct {
    bool done;
    bool ok;
} UnmountCtx;

static void unmount_cb(DADiskRef disk, DADissenterRef dissenter, void *ctx) {
    (void)disk;
    UnmountCtx *u = (UnmountCtx *)ctx;
    u->ok = (dissenter == NULL);
    u->done = true;
}

static void find_child_bsd_name(io_service_t service, char *out, size_t outSz) {
    out[0] = '\0';
    io_iterator_t iter = IO_OBJECT_NULL;
    if (IORegistryEntryCreateIterator(service, kIOServicePlane, kIORegistryIterateRecursively, &iter) != KERN_SUCCESS)
        return;
    io_object_t obj;
    while ((obj = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
        if (IOObjectConformsTo(obj, kIOMediaClass)) {
            CFTypeRef prop = IORegistryEntryCreateCFProperty(obj, CFSTR(kIOBSDNameKey), kCFAllocatorDefault, 0);
            if (prop && CFGetTypeID(prop) == CFStringGetTypeID()) {
                CFStringGetCString((CFStringRef)prop, out, (CFIndex)outSz, kCFStringEncodingUTF8);
                CFRelease(prop);
                IOObjectRelease(obj);
                break;
            }
            if (prop) CFRelease(prop);
        }
        IOObjectRelease(obj);
    }
    IOObjectRelease(iter);
}

static void unmount_bsd_disk(const char *bsdName) {
    if (!bsdName || !bsdName[0]) return;
    DASessionRef sess = DASessionCreate(kCFAllocatorDefault);
    if (!sess) return;
    DASessionScheduleWithRunLoop(sess, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    DADiskRef disk = DADiskCreateFromBSDName(kCFAllocatorDefault, sess, bsdName);
    if (disk) {
        UnmountCtx ctx = {false, false};
        DADiskUnmount(disk, kDADiskUnmountOptionWhole | kDADiskUnmountOptionForce, unmount_cb, &ctx);
        double deadline = now_sec() + 5.0;
        while (!ctx.done && now_sec() < deadline) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
        }
        CFRelease(disk);
    }
    DASessionUnscheduleFromRunLoop(sess, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    CFRelease(sess);
}

static bool bd_open(BDHandle *h, bool exclusive, char *errBuf, size_t errSz) {
    memset(h, 0, sizeof(*h));
    const char *classes[] = {"IOBDServices", "IODVDServices", "IOCompactDiscServices"};
    for (int i = 0; i < 3; i++) {
        CFMutableDictionaryRef match = IOServiceMatching(classes[i]);
        if (!match) continue;
        io_iterator_t iter = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS) {
            io_service_t svc = IOIteratorNext(iter);
            IOObjectRelease(iter);
            if (svc != IO_OBJECT_NULL) {
                h->service = svc;
                break;
            }
        }
    }
    if (!h->service) {
        if (errBuf) snprintf(errBuf, errSz, "未检测到外置蓝光/DVD 光驱，请检查 USB 连接。");
        return false;
    }

    find_child_bsd_name(h->service, h->bsdName, sizeof(h->bsdName));

    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(
        h->service, kIOMMCDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &h->plugIn, &score);
    if (kr != kIOReturnSuccess || !h->plugIn) {
        if (errBuf) snprintf(errBuf, errSz, "无法创建光驱 MMC 插件接口 (0x%08x)。", kr);
        return false;
    }

    HRESULT hr = (*h->plugIn)->QueryInterface(
        h->plugIn, CFUUIDGetUUIDBytes(kIOMMCDeviceInterfaceID), (LPVOID *)&h->mmc);
    if (hr != S_OK || !h->mmc) {
        if (errBuf) snprintf(errBuf, errSz, "无法查询 MMCDeviceInterface (0x%08x)。", (unsigned)hr);
        return false;
    }

    if (!exclusive) return true;

    h->dev = (*h->mmc)->GetSCSITaskDeviceInterface(h->mmc);
    if (!h->dev) {
        if (errBuf) snprintf(errBuf, errSz, "无法获取 SCSITaskDeviceInterface。");
        return false;
    }

    for (int attempt = 0; attempt < 6; attempt++) {
        if (h->bsdName[0]) unmount_bsd_disk(h->bsdName);
        kr = (*h->dev)->ObtainExclusiveAccess(h->dev);
        if (kr == kIOReturnSuccess) {
            h->hasExclusive = true;
            break;
        }
        usleep(200000);
    }
    if (!h->hasExclusive) {
        if (errBuf) snprintf(errBuf, errSz, "获取光驱独占锁失败 (0x%08x)，请关闭占用光驱的程序后重试。", kr);
        return false;
    }

    h->task = (*h->dev)->CreateSCSITask(h->dev);
    if (!h->task) {
        if (errBuf) snprintf(errBuf, errSz, "创建 SCSI 任务失败。");
        return false;
    }
    return true;
}

static void bd_close(BDHandle *h) {
    if (h->task) { (*h->task)->Release(h->task); h->task = NULL; }
    if (h->dev) {
        if (h->hasExclusive) (*h->dev)->ReleaseExclusiveAccess(h->dev);
        (*h->dev)->Release(h->dev);
        h->dev = NULL;
    }
    if (h->mmc) { (*h->mmc)->Release(h->mmc); h->mmc = NULL; }
    if (h->plugIn) { IODestroyPlugInInterface(h->plugIn); h->plugIn = NULL; }
    if (h->service) { IOObjectRelease(h->service); h->service = IO_OBJECT_NULL; }
}

static SCSIRes scsi_exec(BDHandle *h, const uint8_t *cdb, uint8_t cdbLen,
                         void *buf, uint64_t bufLen, uint8_t dir, uint32_t timeoutMs) {
    SCSIRes r;
    memset(&r, 0, sizeof(r));
    SCSITaskInterface **t = h->task;
    (*t)->ResetForNewTask(t);
    r.kr = (*t)->SetCommandDescriptorBlock(t, (UInt8 *)cdb, cdbLen);
    if (r.kr != kIOReturnSuccess) return r;

    if (buf && bufLen > 0 && dir != kSCSIDataTransfer_NoDataTransfer) {
        SCSITaskSGElement sg;
        sg.address = (IOVirtualAddress)buf;
        sg.length = bufLen;
        r.kr = (*t)->SetScatterGatherEntries(t, &sg, 1, bufLen, dir);
        if (r.kr != kIOReturnSuccess) return r;
    } else {
        r.kr = (*t)->SetScatterGatherEntries(t, NULL, 0, 0, kSCSIDataTransfer_NoDataTransfer);
        if (r.kr != kIOReturnSuccess) return r;
    }

    r.kr = (*t)->SetTimeoutDuration(t, timeoutMs);
    if (r.kr != kIOReturnSuccess) return r;

    SCSI_Sense_Data sense;
    memset(&sense, 0, sizeof(sense));
    r.kr = (*t)->ExecuteTaskSync(t, &sense, &r.status, &r.transferred);
    r.sk = sense.SENSE_KEY & 0x0F;
    r.asc = sense.ADDITIONAL_SENSE_CODE;
    r.ascq = sense.ADDITIONAL_SENSE_CODE_QUALIFIER;
    r.ok = (r.kr == kIOReturnSuccess && r.status == kSCSITaskStatus_GOOD);
    return r;
}

static bool is_drive_busy_sense(const SCSIRes *r) {
    return (r->status == kSCSITaskStatus_CHECK_CONDITION && r->sk == 0x02 && r->asc == 0x04 &&
            (r->ascq == 0x07 || r->ascq == 0x08 || r->ascq == 0x01 || r->ascq == 0x04));
}

static bool is_unit_attention(const SCSIRes *r) {
    return (r->status == kSCSITaskStatus_CHECK_CONDITION && r->sk == 0x06);
}

static bool is_retryable_write_err(const SCSIRes *r) {
    return is_drive_busy_sense(r) || is_unit_attention(r);
}

static void parse_track_buf(const uint8_t buf[48], SLTrackInfo *ti) {
    memset(ti, 0, sizeof(*ti));
    ti->trackNo = buf[2] | ((uint16_t)buf[32] << 8);
    ti->sessionNo = buf[3] | ((uint16_t)buf[33] << 8);
    ti->damage = (buf[5] & 0x20) != 0;
    ti->rt = (buf[6] & 0x80) != 0;
    ti->blank = (buf[6] & 0x40) != 0;
    ti->nwaValid = (buf[7] & 0x01) != 0;
    ti->lraValid = (buf[7] & 0x02) != 0;
    ti->startAddr = be32(&buf[8]);
    ti->nwa = be32(&buf[12]);
    ti->freeBlocks = be32(&buf[16]);
    ti->packetSize = be32(&buf[20]);
    ti->trackSize = be32(&buf[24]);
    ti->lra = be32(&buf[28]);
}

static void finalize_drive_summary(SLDriveInfo *out) {
    out->totalBlocks = 0;
    out->usedBlocks = 0;
    out->canWrite = false;
    out->activeTrackNo = 0;
    out->activeNwa = 0;
    out->activeFreeBlocks = 0;
    out->activePacketSize = out->isBD ? 32 : 16;

    for (uint32_t i = 0; i < out->trackCount; i++) {
        const SLTrackInfo *ti = &out->tracks[i];
        uint32_t end = ti->startAddr + ti->trackSize;
        if (end > out->totalBlocks) out->totalBlocks = end;
        if (ti->trackSize > ti->freeBlocks) out->usedBlocks += (ti->trackSize - ti->freeBlocks);
    }

    if ((out->discStatus == 0 || out->discStatus == 1) && out->trackCount > 0) {
        const SLTrackInfo *last = &out->tracks[out->trackCount - 1];
        out->activeTrackNo = last->trackNo;
        out->activeNwa = last->nwa;
        out->activeFreeBlocks = last->freeBlocks;
        if (last->packetSize > 0 && last->packetSize <= 32) out->activePacketSize = last->packetSize;
        if (last->nwaValid && !last->damage && last->freeBlocks > 0) out->canWrite = true;
    }
}

// Non-exclusive drive probe using MMCDeviceInterface (does NOT unmount Finder volumes!)
bool sl_probe_drive(SLDriveInfo *out) {
    memset(out, 0, sizeof(*out));
    BDHandle h;
    if (!bd_open(&h, false, out->errorMsg, sizeof(out->errorMsg))) {
        bd_close(&h);
        return false;
    }
    out->found = true;
    snprintf(out->bsdName, sizeof(out->bsdName), "%s", h.bsdName);

    SCSITaskStatus st = 0;
    SCSI_Sense_Data sense;
    memset(&sense, 0, sizeof(sense));

    // 1. INQUIRY
    SCSICmd_INQUIRY_StandardData inq;
    memset(&inq, 0, sizeof(inq));
    if ((*h.mmc)->Inquiry(h.mmc, &inq, sizeof(inq), &st, &sense) == kIOReturnSuccess &&
        st == kSCSITaskStatus_GOOD) {
        trim_copy(out->vendor, sizeof(out->vendor), inq.VENDOR_IDENTIFICATION, 8);
        trim_copy(out->product, sizeof(out->product), inq.PRODUCT_IDENTIFICATION, 16);
        trim_copy(out->revision, sizeof(out->revision), inq.PRODUCT_REVISION_LEVEL, 4);
    }

    // 2. TEST UNIT READY (retry briefly if becoming ready)
    bool ready = false;
    for (int i = 0; i < 4; i++) {
        memset(&sense, 0, sizeof(sense));
        IOReturn kr = (*h.mmc)->TestUnitReady(h.mmc, &st, &sense);
        if (kr == kIOReturnSuccess && st == kSCSITaskStatus_GOOD) {
            ready = true;
            break;
        }
        uint8_t sk = sense.SENSE_KEY & 0x0F;
        if (sk == 0x06) { usleep(150000); continue; } // Unit attention
        if (sk == 0x02 && sense.ADDITIONAL_SENSE_CODE == 0x04) { usleep(250000); continue; }
        break;
    }
    out->hasMedia = ready;
    if (!ready) {
        snprintf(out->profileName, sizeof(out->profileName), "无光盘");
        if ((sense.SENSE_KEY & 0x0F) == 0x02 && sense.ADDITIONAL_SENSE_CODE == 0x3A) {
            snprintf(out->errorMsg, sizeof(out->errorMsg), "光驱已连接，等待放入光盘。");
        } else {
            snprintf(out->errorMsg, sizeof(out->errorMsg), "光驱未就绪 (Sense %X/%02X/%02X)。",
                     sense.SENSE_KEY & 0x0F, sense.ADDITIONAL_SENSE_CODE,
                     sense.ADDITIONAL_SENSE_CODE_QUALIFIER);
        }
        bd_close(&h);
        return true;
    }

    // 3. GET CONFIGURATION (current profile)
    uint8_t cfg[16] = {0};
    memset(&sense, 0, sizeof(sense));
    if ((*h.mmc)->GetConfiguration(h.mmc, 0x02, 0x0000, cfg, sizeof(cfg), &st, &sense) == kIOReturnSuccess &&
        st == kSCSITaskStatus_GOOD) {
        out->profile = be16(&cfg[6]);
        const char *pn = profile_name(out->profile, &out->isBD, &out->isDVD, &out->isCD);
        snprintf(out->profileName, sizeof(out->profileName), "%s", pn);
    }

    // 4. GET PERFORMANCE V2 (Type=0x03 Write Speed Descriptors)
    uint8_t perf[256] = {0};
    memset(&sense, 0, sizeof(sense));
    out->maxReadKbps = out->isBD ? 26974 : (out->isDVD ? 11080 : 4234);
    if ((*h.mmc)->GetPerformanceV2(h.mmc, 0x00, 0, 14, 0x03, perf, sizeof(perf), &st, &sense) == kIOReturnSuccess &&
        st == kSCSITaskStatus_GOOD) {
        uint32_t dataLen = be32(&perf[0]);
        uint32_t avail = (dataLen + 4 < sizeof(perf)) ? (dataLen + 4) : (uint32_t)sizeof(perf);
        for (uint32_t off = 8; off + 16 <= avail && out->speedCount < 8; off += 16) {
            uint32_t wSpd = be32(&perf[off + 12]);
            if (wSpd > 0) out->writeSpeedsKbps[out->speedCount++] = wSpd;
        }
    }

    // 5. READ DISC INFORMATION
    uint8_t di[64] = {0};
    memset(&sense, 0, sizeof(sense));
    if ((*h.mmc)->ReadDiscInformation(h.mmc, di, sizeof(di), &st, &sense) == kIOReturnSuccess &&
        st == kSCSITaskStatus_GOOD) {
        out->discStatus = di[2] & 0x03;
        out->lastSessionStatus = (di[2] >> 2) & 0x03;
        out->erasable = (di[2] & 0x10) != 0;
        out->numSessions = di[4] | ((uint16_t)di[9] << 8);
        out->lastTrack = di[6] | ((uint16_t)di[11] << 8);
    }

    // 6. READ TRACK INFORMATION for each track
    uint32_t maxT = out->lastTrack > 32 ? 32 : out->lastTrack;
    for (uint32_t t = 1; t <= maxT; t++) {
        uint8_t tb[48] = {0};
        memset(&sense, 0, sizeof(sense));
        if ((*h.mmc)->ReadTrackInformationV2(h.mmc, 0, 0x01, t, tb, sizeof(tb), &st, &sense) == kIOReturnSuccess &&
            st == kSCSITaskStatus_GOOD) {
            parse_track_buf(tb, &out->tracks[out->trackCount]);
            out->trackCount++;
        }
    }

    finalize_drive_summary(out);
    bd_close(&h);
    return true;
}

// Exclusive-mode helper queries (retry transient busy / UNIT ATTENTION after reopen)
static bool excl_read_disc_info(BDHandle *h, uint8_t out[64]) {
    uint8_t cdb[10] = {0x51, 0, 0, 0, 0, 0, 0, 0, 64, 0};
    for (int i = 0; i < 6; i++) {
        memset(out, 0, 64);
        SCSIRes r = scsi_exec(h, cdb, 10, out, 64, kSCSIDataTransfer_FromTargetToInitiator, 10000);
        if (r.ok) return true;
        if (is_retryable_write_err(&r) && i < 5) {
            usleep(200000);
            continue;
        }
        return false;
    }
    return false;
}

static bool excl_read_track_info(BDHandle *h, uint32_t trackNo, SLTrackInfo *ti) {
    uint8_t cdb[10] = {0x52, 0x01, 0, 0, 0, 0, 0, 0, 48, 0};
    put_be32(&cdb[2], trackNo);
    uint8_t buf[48] = {0};
    for (int i = 0; i < 6; i++) {
        memset(buf, 0, sizeof(buf));
        SCSIRes r = scsi_exec(h, cdb, 10, buf, sizeof(buf), kSCSIDataTransfer_FromTargetToInitiator, 10000);
        if (r.ok) {
            parse_track_buf(buf, ti);
            return true;
        }
        if (is_retryable_write_err(&r) && i < 5) {
            usleep(200000);
            continue;
        }
        return false;
    }
    return false;
}

static bool excl_set_streaming(BDHandle *h, uint32_t startLba, uint32_t endLba,
                               uint32_t readKbps, uint32_t writeKbps, SCSIRes *outRes) {
    uint8_t desc[28];
    memset(desc, 0, sizeof(desc));
    put_be32(&desc[4], startLba);
    put_be32(&desc[8], endLba);
    put_be32(&desc[12], readKbps);
    put_be32(&desc[16], 1000);
    put_be32(&desc[20], writeKbps);
    put_be32(&desc[24], 1000);
    uint8_t cdb[12] = {0xB6, 0, 0, 0, 0, 0, 0, 0, 0x00, 0, 28, 0};
    SCSIRes r = scsi_exec(h, cdb, 12, desc, sizeof(desc), kSCSIDataTransfer_FromInitiatorToTarget, 10000);
    if (outRes) *outRes = r;
    return r.ok;
}

static bool excl_wait_ready(BDHandle *h, double maxWaitSec, SCSIRes *lastRes) {
    double deadline = now_sec() + maxWaitSec;
    uint8_t cdb[6] = {0x00, 0, 0, 0, 0, 0};
    while (now_sec() < deadline) {
        SCSIRes r = scsi_exec(h, cdb, 6, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 15000);
        if (lastRes) *lastRes = r;
        if (r.ok) return true;
        if (is_drive_busy_sense(&r) || (r.status == kSCSITaskStatus_CHECK_CONDITION && r.sk == 0x06)) {
            usleep(200000);
            continue;
        }
        return false;
    }
    return false;
}

static bool excl_sync_cache(BDHandle *h, SCSIRes *outRes) {
    uint8_t cdb[10] = {0x35, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    for (int i = 0; i < 300; i++) {
        SCSIRes r = scsi_exec(h, cdb, 10, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 180000);
        if (outRes) *outRes = r;
        if (r.ok) return true;
        if (is_retryable_write_err(&r)) {
            usleep(100000);
            continue;
        }
        return false;
    }
    return false;
}

static bool excl_close_track_session(BDHandle *h, uint8_t closeFunc, uint16_t trackNo, SCSIRes *outRes) {
    // MMC-5 CLOSE TRACK/SESSION (0x5B): byte1=IMMED(0), byte2=CloseFunction, bytes4..5=TrackNo
    uint8_t cdb[10] = {0x5B, 0x00, closeFunc, 0, 0, 0, 0, 0, 0, 0};
    put_be16(&cdb[4], trackNo);
    for (int i = 0; i < 300; i++) {
        SCSIRes r = scsi_exec(h, cdb, 10, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 300000);
        if (outRes) *outRes = r;
        if (r.ok) return excl_wait_ready(h, 300.0, outRes);
        if (is_drive_busy_sense(&r)) {
            usleep(200000);
            continue;
        }
        return false;
    }
    return false;
}

static IOPMAssertionID begin_sleep_guard(void) {
    IOPMAssertionID aid = 0;
    IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleSystemSleep,
        kIOPMAssertionLevelOn,
        CFSTR("SnowLeopard Optical Disc Burn/Verify"),
        &aid);
    return aid;
}

static void end_sleep_guard(IOPMAssertionID aid) {
    if (aid != 0) IOPMAssertionRelease(aid);
}

// Run full VERIFY(10) + READ(10) verification across [startLba .. startLba + totalSectors - 1]
// If compareFile != NULL, compares exact expectedBytes against the file;
// else if useSeedPattern == true, compares against deterministic (seed, LBA) pattern.
static bool run_verify_pipeline(
    BDHandle *h,
    uint32_t startLba,
    uint32_t paddedSectors,
    uint64_t expectedBytes,
    uint32_t chunkSectors,
    bool isBD,
    bool isDVD,
    bool runHwVerify,
    FILE *compareFile,
    bool useSeedPattern,
    uint64_t seed,
    const uint8_t *expectedSha256,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    double baseMB = speed_base_mbps(isBD, isDVD);
    uint32_t readSectors = (uint32_t)((expectedBytes + SECTOR_SIZE - 1) / SECTOR_SIZE);
    if (readSectors == 0) readSectors = paddedSectors;

    // Step 1: Hardware VERIFY(10) in 2048-sector (4 MiB) continuous chunks
    if (runHwVerify) {
        double vt0 = now_sec();
        double lastRep = vt0;
        uint32_t lastOff = 0;
        const uint32_t vChunk = 2048;
        emit_log(cb, ctx, "verify", 0.0, 0, (uint64_t)paddedSectors * SECTOR_SIZE, 0, 0, 0, 0,
                 res->lwipRetries, 0, "开始硬件光头校验 VERIFY(10)：LBA 0x%X (+%u 扇区)", startLba, paddedSectors);

        for (uint32_t off = 0; off < paddedSectors; ) {
            if (cancelFlag && *cancelFlag) {
                res->canceled = true;
                res->code = 1;
                snprintf(res->errorMsg, sizeof(res->errorMsg), "用户取消了硬件校验。");
                return false;
            }
            uint32_t n = (paddedSectors - off >= vChunk) ? vChunk : (paddedSectors - off);
            uint32_t lba = startLba + off;
            uint8_t cdb[10] = {0x2F, 0, 0, 0, 0, 0, 0, 0, 0, 0};
            put_be32(&cdb[2], lba);
            put_be16(&cdb[7], (uint16_t)n);
            SCSIRes vr = scsi_exec(h, cdb, 10, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 60000);
            if (!vr.ok) {
                res->verifyErrors++;
                emit_log(cb, ctx, "verify", (double)off / paddedSectors, (uint64_t)off * SECTOR_SIZE,
                         (uint64_t)paddedSectors * SECTOR_SIZE, 0, 0, 0, 0, res->lwipRetries,
                         res->verifyErrors,
                         "[SCSI ERR] VERIFY(10) 失败 @ LBA 0x%X: Sense %X/%02X/%02X (kr=0x%08x)",
                         lba, vr.sk, vr.asc, vr.ascq, vr.kr);
                if (res->verifyErrors >= 5) break;
            }
            off += n;
            double now = now_sec();
            if (now - lastRep >= 0.4 || off == paddedSectors) {
                double segMB = (double)(off - lastOff) * SECTOR_SIZE / (1024.0 * 1024.0);
                double curMB = (now - lastRep > 0.01) ? (segMB / (now - lastRep)) : 0.0;
                double avgMB = ((double)off * SECTOR_SIZE / (1024.0 * 1024.0)) / (now - vt0 > 0.01 ? now - vt0 : 0.01);
                emit_log(cb, ctx, "verify", (double)off / paddedSectors,
                         (uint64_t)off * SECTOR_SIZE, (uint64_t)paddedSectors * SECTOR_SIZE,
                         curMB, avgMB, curMB / baseMB, 0, res->lwipRetries, res->verifyErrors, NULL);
                lastRep = now;
                lastOff = off;
            }
        }
        res->verifySec = now_sec() - vt0;
        res->avgVerifyMBps = ((double)paddedSectors * SECTOR_SIZE / (1024.0 * 1024.0)) /
                             (res->verifySec > 0.01 ? res->verifySec : 0.01);
        emit_log(cb, ctx, "verify", 1.0, (uint64_t)paddedSectors * SECTOR_SIZE,
                 (uint64_t)paddedSectors * SECTOR_SIZE, res->avgVerifyMBps, res->avgVerifyMBps,
                 res->avgVerifyMBps / baseMB, 0, res->lwipRetries, res->verifyErrors,
                 "VERIFY(10) 完成：耗时 %.1fs，均速 %.2f MB/s (%.2fx)，错误=%u",
                 res->verifySec, res->avgVerifyMBps, res->avgVerifyMBps / baseMB, res->verifyErrors);
    }

    // Step 2: Full READ(10) byte-for-byte & SHA-256 verification (periodic FUA=1 every 64 chunks)
    double rt0 = now_sec();
    double lastRep = rt0;
    uint32_t lastOff = 0;
    uint8_t rbuf[MAX_CHUNK_BYTES];
    uint8_t expBuf[MAX_CHUNK_BYTES];
    CC_SHA256_CTX rSha;
    CC_SHA256_Init(&rSha);
    if (compareFile) fseeko(compareFile, 0, SEEK_SET);

    emit_log(cb, ctx, "readback", 0.0, 0, expectedBytes, 0, 0, 0, 0, res->lwipRetries,
             res->verifyErrors, "开始全量回读与 SHA-256 校验（%.2f MiB）…",
             (double)expectedBytes / (1024.0 * 1024.0));

    uint64_t hashedBytes = 0;
    double rMaxMs = 0.0;
    uint32_t chunkIdx = 0;

    for (uint32_t off = 0; off < readSectors; ) {
        if (cancelFlag && *cancelFlag) {
            res->canceled = true;
            res->code = 1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "用户取消了回读校验。");
            return false;
        }
        uint32_t n = (readSectors - off >= chunkSectors) ? chunkSectors : (readSectors - off);
        uint32_t lba = startLba + off;
        bool useFua = (chunkIdx == 0 || off + n >= readSectors || (chunkIdx % 64) == 0);
        uint8_t cdb[10] = {0x28, (uint8_t)(useFua ? 0x08 : 0x00), 0, 0, 0, 0, 0, 0, 0, 0};
        put_be32(&cdb[2], lba);
        put_be16(&cdb[7], (uint16_t)n);

        double ct0 = now_sec();
        SCSIRes rr = scsi_exec(h, cdb, 10, rbuf, (uint64_t)n * SECTOR_SIZE,
                               kSCSIDataTransfer_FromTargetToInitiator, 30000);
        double cms = (now_sec() - ct0) * 1000.0;
        if (cms > rMaxMs) rMaxMs = cms;

        if (!rr.ok || rr.transferred != (uint64_t)n * SECTOR_SIZE) {
            res->readErrors++;
            emit_log(cb, ctx, "readback", (double)off / readSectors, hashedBytes, expectedBytes,
                     0, 0, 0, rMaxMs, res->lwipRetries, res->verifyErrors + res->readErrors + res->dataErrors,
                     "[SCSI ERR] READ(10) 失败 @ LBA 0x%X: Sense %X/%02X/%02X (kr=0x%08x)",
                     lba, rr.sk, rr.asc, rr.ascq, rr.kr);
            if (res->readErrors >= 5) break;
            off += n;
            chunkIdx++;
            continue;
        }

        uint64_t validLen = (uint64_t)n * SECTOR_SIZE;
        if (hashedBytes + validLen > expectedBytes) validLen = expectedBytes - hashedBytes;
        CC_SHA256_Update(&rSha, rbuf, (CC_LONG)validLen);

        if (compareFile) {
            size_t got = fread(expBuf, 1, (size_t)validLen, compareFile);
            if (got != (size_t)validLen || memcmp(rbuf, expBuf, (size_t)validLen) != 0) {
                res->dataErrors++;
                emit_log(cb, ctx, "readback", (double)off / readSectors, hashedBytes, expectedBytes,
                         0, 0, 0, rMaxMs, res->lwipRetries,
                         res->verifyErrors + res->readErrors + res->dataErrors,
                         "[DATA ERR] 逐字节比对不一致 @ LBA 0x%X！", lba);
            }
        } else if (useSeedPattern) {
            for (uint32_t s = 0; s < n; s++) {
                fill_sector_pattern(expBuf + s * SECTOR_SIZE, lba + s, seed);
            }
            if (memcmp(rbuf, expBuf, (size_t)validLen) != 0) {
                res->dataErrors++;
                emit_log(cb, ctx, "readback", (double)off / readSectors, hashedBytes, expectedBytes,
                         0, 0, 0, rMaxMs, res->lwipRetries,
                         res->verifyErrors + res->readErrors + res->dataErrors,
                         "[DATA ERR] 确定性测试图样不匹配 @ LBA 0x%X！", lba);
            }
        }

        hashedBytes += validLen;
        off += n;
        chunkIdx++;

        double now = now_sec();
        if (now - lastRep >= 0.4 || off == readSectors) {
            double segMB = (double)(off - lastOff) * SECTOR_SIZE / (1024.0 * 1024.0);
            double curMB = (now - lastRep > 0.01) ? (segMB / (now - lastRep)) : 0.0;
            double avgMB = ((double)hashedBytes / (1024.0 * 1024.0)) / (now - rt0 > 0.01 ? now - rt0 : 0.01);
            emit_log(cb, ctx, "readback", (double)off / readSectors, hashedBytes, expectedBytes,
                     curMB, avgMB, curMB / baseMB, rMaxMs, res->lwipRetries,
                     res->verifyErrors + res->readErrors + res->dataErrors, NULL);
            lastRep = now;
            lastOff = off;
        }
    }

    res->readSec = now_sec() - rt0;
    res->avgReadMBps = ((double)hashedBytes / (1024.0 * 1024.0)) / (res->readSec > 0.01 ? res->readSec : 0.01);

    uint8_t rDigest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(rDigest, &rSha);
    hex_sha256(rDigest, res->readSha256);

    if (expectedSha256) {
        res->shaMatch = (memcmp(expectedSha256, rDigest, CC_SHA256_DIGEST_LENGTH) == 0);
    } else {
        res->shaMatch = (res->readErrors == 0 && res->dataErrors == 0);
    }

    emit_log(cb, ctx, "readback", 1.0, hashedBytes, expectedBytes, res->avgReadMBps, res->avgReadMBps,
             res->avgReadMBps / baseMB, rMaxMs, res->lwipRetries,
             res->verifyErrors + res->readErrors + res->dataErrors,
             "回读完成：耗时 %.1fs，均速 %.2f MB/s (%.2fx)，SHA-256=%s (%s)",
             res->readSec, res->avgReadMBps, res->avgReadMBps / baseMB,
             res->readSha256, res->shaMatch ? "匹配" : "不匹配");

    return (res->verifyErrors == 0 && res->readErrors == 0 && res->dataErrors == 0 && res->shaMatch);
}

int sl_burn_iso(
    const char *isoPath,
    uint32_t speedX,
    bool useStreamW12,
    bool closeSession,
    bool finalizeDisc,
    bool verifyAfter,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    struct stat st;
    if (!isoPath || stat(isoPath, &st) != 0 || st.st_size <= 0) {
        res->code = -1;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "无法读取 ISO 镜像文件：%s", isoPath ? isoPath : "(空)");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    uint64_t isoBytes = (uint64_t)st.st_size;
    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "未检测到可用光盘。");
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }
    if (!info.canWrite) {
        res->code = -3;
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "当前光盘不可写入（状态=%u，剩余=%u 扇区）。请放入全新空白盘或可追加盘。",
                 info.discStatus, info.activeFreeBlocks);
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    uint32_t chunkSectors = info.isBD ? 32 : 16;
    uint32_t isoSectors = (uint32_t)((isoBytes + SECTOR_SIZE - 1) / SECTOR_SIZE);
    uint32_t paddedSectors = ((isoSectors + chunkSectors - 1) / chunkSectors) * chunkSectors;
    if (paddedSectors > info.activeFreeBlocks) {
        res->code = -4;
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "镜像超出光盘剩余空间：需要 %.2f GiB (%u 扇区)，光盘剩余 %.2f GiB (%u 扇区)。",
                 (double)paddedSectors * 2048.0 / 1073741824.0, paddedSectors,
                 (double)info.activeFreeBlocks * 2048.0 / 1073741824.0, info.activeFreeBlocks);
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    FILE *fp = fopen(isoPath, "rb");
    if (!fp) {
        res->code = -5;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "打开 ISO 文件失败：%s", isoPath);
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        fclose(fp);
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    // Wait for drive to settle after exclusive open (handles UNIT ATTENTION / 2/04/xx).
    excl_wait_ready(&h, 60.0, NULL);

    // Re-read authoritative NWA under exclusive lock
    uint8_t di[64];
    SLTrackInfo ti;
    if (!excl_read_disc_info(&h, di)) {
        snprintf(res->errorMsg, sizeof(res->errorMsg), "独占模式下读取盘片信息失败。");
        res->code = -7;
        goto cleanup;
    }
    uint16_t lastTrack = di[6] | ((uint16_t)di[11] << 8);
    if (!excl_read_track_info(&h, lastTrack, &ti) || !ti.nwaValid || ti.damage || ti.freeBlocks < paddedSectors) {
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "轨道状态校验失败：Track %u NWA_V=%d damage=%d free=%u < need=%u",
                 lastTrack, ti.nwaValid, ti.damage, ti.freeBlocks, paddedSectors);
        res->code = -8;
        goto cleanup;
    }

    bool actuallyStreamW12 = (useStreamW12 && info.isBD);
    uint32_t startLba = ti.nwa;
    uint32_t endLba = startLba + paddedSectors - 1;
    uint32_t writeKbps = speed_to_kbps(speedX, info.isBD, info.isDVD, &info);
    uint32_t readKbps = info.maxReadKbps > 0 ? info.maxReadKbps : (info.isBD ? 26974 : 11080);
    double baseMB = speed_base_mbps(info.isBD, info.isDVD);

    res->startLba = startLba;
    res->bytesProcessed = isoBytes;

    emit_log(cb, ctx, "prepare", 0.5, 0, isoBytes, 0, 0, 0, 0, 0, 0,
             "已锁定 %s %s (%s) | Track %u LBA 0x%X..0x%X (%.2f MiB, %s, 目标 %ux=%u kB/s)",
             info.vendor, info.product, info.profileName, ti.trackNo, startLba, endLba,
             (double)isoBytes / (1024.0 * 1024.0),
             actuallyStreamW12 ? "WRITE(12) Stream=1" : "WRITE(10)",
             speedX, writeKbps);

    SCSIRes sres;
    if (!excl_set_streaming(&h, startLba, endLba, readKbps, writeKbps, &sres)) {
        emit_log(cb, ctx, "prepare", 0.8, 0, isoBytes, 0, 0, 0, 0, 0, 0,
                 "[WARN] SET STREAMING 返回 Sense %X/%02X/%02X，继续按光驱默认策略写入。",
                 sres.sk, sres.asc, sres.ascq);
    }

    uint8_t wbuf[MAX_CHUNK_BYTES];
    CC_SHA256_CTX wSha;
    CC_SHA256_Init(&wSha);

    uint32_t totalClusters = paddedSectors / chunkSectors;
    uint64_t fileRemaining = isoBytes;
    double t0 = now_sec();
    double lastRep = t0;
    uint32_t lastRepClusters = 0;

    for (uint32_t c = 0; c < totalClusters; c++) {
        if (cancelFlag && *cancelFlag) {
            res->canceled = true;
            res->code = 1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "用户中止了刻录，正在同步缓存…");
            emit_log(cb, ctx, "sync", 0.5, (uint64_t)c * chunkSectors * SECTOR_SIZE, isoBytes,
                     0, 0, 0, res->steadyMaxClusterMs, res->lwipRetries, 0, "%s", res->errorMsg);
            excl_sync_cache(&h, NULL);
            goto cleanup;
        }

        uint32_t chunkBytes = chunkSectors * SECTOR_SIZE;
        size_t toRead = (fileRemaining >= chunkBytes) ? chunkBytes : (size_t)fileRemaining;
        if (toRead > 0) {
            if (fread(wbuf, 1, toRead, fp) != toRead) {
                snprintf(res->errorMsg, sizeof(res->errorMsg), "读取 ISO 源文件时发生 I/O 错误。");
                res->code = -9;
                excl_sync_cache(&h, NULL);
                goto cleanup;
            }
            CC_SHA256_Update(&wSha, wbuf, (CC_LONG)toRead);
            fileRemaining -= toRead;
        }
        if (toRead < chunkBytes) {
            memset(wbuf + toRead, 0, chunkBytes - toRead);
        }

        uint32_t lba = startLba + c * chunkSectors;
        double ct0 = now_sec();
        SCSIRes wr;
        int retries = 0;
        while (true) {
            if (actuallyStreamW12) {
                uint8_t cdb[12] = {0xAA, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x80, 0};
                put_be32(&cdb[2], lba);
                put_be32(&cdb[6], chunkSectors);
                wr = scsi_exec(&h, cdb, 12, wbuf, chunkBytes, kSCSIDataTransfer_FromInitiatorToTarget, 240000);
            } else {
                uint8_t cdb[10] = {0x2A, 0, 0, 0, 0, 0, 0, 0, 0, 0};
                put_be32(&cdb[2], lba);
                put_be16(&cdb[7], (uint16_t)chunkSectors);
                wr = scsi_exec(&h, cdb, 10, wbuf, chunkBytes, kSCSIDataTransfer_FromInitiatorToTarget, 240000);
            }
            if (wr.ok) break;
            if (is_retryable_write_err(&wr) && retries < 1200) {
                res->lwipRetries++;
                retries++;
                usleep(50000);
                continue;
            }
            double elapsed = now_sec() - ct0;
            snprintf(res->errorMsg, sizeof(res->errorMsg),
                     "写入失败 @ LBA 0x%X (%.1f MiB): status=0x%02x xfer=%llu elapsed=%.1fs Sense %X/%02X/%02X (kr=0x%08x)",
                     lba, (double)c * chunkBytes / (1024.0 * 1024.0),
                     (unsigned)wr.status, (unsigned long long)wr.transferred, elapsed,
                     wr.sk, wr.asc, wr.ascq, wr.kr);
            res->code = -10;
            emit_log(cb, ctx, "error", (double)c / totalClusters, (uint64_t)c * chunkBytes, isoBytes,
                     0, 0, 0, res->steadyMaxClusterMs, res->lwipRetries, 1, "[SCSI ERR] %s", res->errorMsg);
            // Flush drive cache so it is not left in Sense 2/04/08 (LONG WRITE IN PROGRESS).
            excl_sync_cache(&h, NULL);
            goto cleanup;
        }
        double cms = (now_sec() - ct0) * 1000.0;
        if (c > 0 && cms > res->steadyMaxClusterMs) res->steadyMaxClusterMs = cms;

        res->sectorsWritten = (c + 1) * chunkSectors;
        double now = now_sec();
        if (now - lastRep >= 0.4 || c + 1 == totalClusters) {
            uint64_t doneBytes = (uint64_t)(c + 1) * chunkBytes;
            if (doneBytes > isoBytes) doneBytes = isoBytes;
            double segMB = (double)(c + 1 - lastRepClusters) * chunkBytes / (1024.0 * 1024.0);
            double curMB = (now - lastRep > 0.01) ? (segMB / (now - lastRep)) : 0.0;
            double avgMB = ((double)doneBytes / (1024.0 * 1024.0)) / (now - t0 > 0.01 ? now - t0 : 0.01);
            emit_log(cb, ctx, "write", (double)(c + 1) / totalClusters, doneBytes, isoBytes,
                     curMB, avgMB, curMB / baseMB, res->steadyMaxClusterMs, res->lwipRetries, 0, NULL);
            lastRep = now;
            lastRepClusters = c + 1;
        }
    }

    res->writeSec = now_sec() - t0;
    res->avgWriteMBps = ((double)isoBytes / (1024.0 * 1024.0)) / (res->writeSec > 0.01 ? res->writeSec : 0.01);
    uint8_t wDigest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(wDigest, &wSha);
    hex_sha256(wDigest, res->writeSha256);

    // SYNCHRONIZE CACHE (0x35)
    emit_log(cb, ctx, "sync", 0.2, isoBytes, isoBytes, res->avgWriteMBps, res->avgWriteMBps,
             res->avgWriteMBps / baseMB, res->steadyMaxClusterMs, res->lwipRetries, 0,
             "数据流写入完成（耗时 %.1fs，均速 %.2f MB/s，SHA-256=%s），正在同步光驱缓存…",
             res->writeSec, res->avgWriteMBps, res->writeSha256);
    double st0 = now_sec();
    SCSIRes syncR;
    if (!excl_sync_cache(&h, &syncR)) {
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "SYNCHRONIZE CACHE 失败：status=0x%02x xfer=%llu Sense %X/%02X/%02X (kr=0x%08x)",
                 (unsigned)syncR.status, (unsigned long long)syncR.transferred,
                 syncR.sk, syncR.asc, syncR.ascq, syncR.kr);
        res->code = -11;
        goto cleanup;
    }
    res->syncSec = now_sec() - st0;
    emit_log(cb, ctx, "sync", 1.0, isoBytes, isoBytes, 0, res->avgWriteMBps, 0,
             res->steadyMaxClusterMs, res->lwipRetries, 0, "缓存同步完成（%.2fs）。", res->syncSec);

    // Optional Close Track / Session / Finalize Disc
    if (finalizeDisc || closeSession) {
        double ct0 = now_sec();
        SCSIRes cr;
        emit_log(cb, ctx, "close", 0.2, isoBytes, isoBytes, 0, 0, 0, 0, res->lwipRetries, 0,
                 "正在关闭轨道 Track %u (0x5B func=0x01)…", ti.trackNo);
        if (!excl_close_track_session(&h, 0x01, ti.trackNo, &cr)) {
            emit_log(cb, ctx, "close", 0.4, isoBytes, isoBytes, 0, 0, 0, 0, res->lwipRetries, 0,
                     "[WARN] Close Track 返回 Sense %X/%02X/%02X，继续尝试关闭会话/封盘。",
                     cr.sk, cr.asc, cr.ascq);
        }

        if (finalizeDisc) {
            emit_log(cb, ctx, "close", 0.6, isoBytes, isoBytes, 0, 0, 0, 0, res->lwipRetries, 0,
                     "正在封盘为只读光盘 (0x5B Finalize)…");
            bool closed = excl_close_track_session(&h, 0x06, 0, &cr);
            if (!closed) closed = excl_close_track_session(&h, 0x05, 0, &cr);
            if (!closed) closed = excl_close_track_session(&h, 0x02, 0, &cr);
            if (!closed) {
                snprintf(res->errorMsg, sizeof(res->errorMsg),
                         "封盘失败：Sense %X/%02X/%02X (kr=0x%08x)", cr.sk, cr.asc, cr.ascq, cr.kr);
                res->code = -12;
                goto cleanup;
            }
        } else {
            emit_log(cb, ctx, "close", 0.6, isoBytes, isoBytes, 0, 0, 0, 0, res->lwipRetries, 0,
                     "正在关闭当前会话（保留盘片可追加，0x5B func=0x02）…");
            if (!excl_close_track_session(&h, 0x02, 0, &cr)) {
                snprintf(res->errorMsg, sizeof(res->errorMsg),
                         "关闭会话失败：Sense %X/%02X/%02X (kr=0x%08x)", cr.sk, cr.asc, cr.ascq, cr.kr);
                res->code = -12;
                goto cleanup;
            }
        }
        res->closeSec = now_sec() - ct0;
        emit_log(cb, ctx, "close", 1.0, isoBytes, isoBytes, 0, 0, 0, 0, res->lwipRetries, 0,
                 "%s完成（耗时 %.1fs）。", finalizeDisc ? "封盘" : "关闭会话", res->closeSec);
    }

    // Verification
    if (verifyAfter) {
        excl_set_streaming(&h, startLba, endLba, readKbps, writeKbps, NULL);
        bool ok = run_verify_pipeline(
            &h, startLba, paddedSectors, isoBytes, chunkSectors, info.isBD, info.isDVD,
            true, fp, false, 0, wDigest, cancelFlag, cb, ctx, res);
        res->passed = ok;
        res->code = ok ? 0 : (res->canceled ? 1 : -13);
        if (!ok && !res->canceled && !res->errorMsg[0]) {
            snprintf(res->errorMsg, sizeof(res->errorMsg),
                     "刻后校验未通过：verifyErr=%u, readErr=%u, dataErr=%u, shaMatch=%s",
                     res->verifyErrors, res->readErrors, res->dataErrors, res->shaMatch ? "YES" : "NO");
        }
    } else {
        res->passed = true;
        res->shaMatch = true;
        res->code = 0;
    }

    // Post-burn track info
    SLTrackInfo tiAfter;
    if (excl_read_track_info(&h, lastTrack, &tiAfter)) {
        res->newNwa = tiAfter.nwa;
        res->freeAfter = tiAfter.freeBlocks;
    }

cleanup:
    fclose(fp);
    bd_close(&h);
    end_sleep_guard(guard);
    if (res->code == 0) {
        if (verifyAfter) {
            emit_log(cb, ctx, "done", 1.0, isoBytes, isoBytes, 0, res->avgWriteMBps, 0,
                     res->steadyMaxClusterMs, res->lwipRetries, 0,
                     "全部完成并通过校验！写入 %.1fs + 校验 %.1fs，0 错误。",
                     res->writeSec, res->verifySec + res->readSec);
        } else {
            emit_log(cb, ctx, "done", 1.0, isoBytes, isoBytes, 0, res->avgWriteMBps, 0,
                     res->steadyMaxClusterMs, res->lwipRetries, 0,
                     "写入完成（未执行刻后校验）。写入 %.1fs。",
                     res->writeSec);
        }
    } else if (!res->canceled && res->errorMsg[0]) {
        emit_log(cb, ctx, "error", 0, 0, isoBytes, 0, 0, 0, 0, res->lwipRetries, 1, "%s", res->errorMsg);
    }
    return res->code;
}

int sl_write_test(
    uint32_t mib,
    uint32_t speedX,
    bool useStreamW12,
    uint64_t seed,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    uint64_t totalBytes = (uint64_t)mib * 1024ULL * 1024ULL;
    uint32_t totalSectors = mib * 512;
    if (mib == 0) {
        res->code = -1;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "测试容量必须大于 0 MiB。");
        return res->code;
    }

    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia || !info.canWrite) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "当前光盘不可追加写入。");
        emit_log(cb, ctx, "error", 0, 0, totalBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    uint32_t chunkSectors = info.isBD ? 32 : 16;
    if (totalSectors > info.activeFreeBlocks) {
        res->code = -4;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "剩余空间不足：需要 %u MiB，剩余 %.2f GiB。",
                 mib, (double)info.activeFreeBlocks * 2048.0 / 1073741824.0);
        emit_log(cb, ctx, "error", 0, 0, totalBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, totalBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    // Wait for drive to settle after exclusive open (handles UNIT ATTENTION / 2/04/xx).
    excl_wait_ready(&h, 60.0, NULL);

    uint8_t di[64];
    SLTrackInfo ti;
    if (!excl_read_disc_info(&h, di)) {
        snprintf(res->errorMsg, sizeof(res->errorMsg), "读取盘片信息失败。");
        res->code = -7;
        goto cleanup;
    }
    uint16_t lastTrack = di[6] | ((uint16_t)di[11] << 8);
    if (!excl_read_track_info(&h, lastTrack, &ti) || !ti.nwaValid || ti.damage ||
        (ti.nwa % chunkSectors) != 0 || ti.freeBlocks < totalSectors) {
        snprintf(res->errorMsg, sizeof(res->errorMsg), "轨道不可安全追加（Track %u NWA=0x%X）。", lastTrack, ti.nwa);
        res->code = -8;
        goto cleanup;
    }

    bool actuallyStreamW12 = (useStreamW12 && info.isBD);
    uint32_t startLba = ti.nwa;
    uint32_t endLba = startLba + totalSectors - 1;
    uint32_t writeKbps = speed_to_kbps(speedX, info.isBD, info.isDVD, &info);
    uint32_t readKbps = info.maxReadKbps > 0 ? info.maxReadKbps : (info.isBD ? 26974 : 11080);
    double baseMB = speed_base_mbps(info.isBD, info.isDVD);

    res->startLba = startLba;
    res->bytesProcessed = totalBytes;

    emit_log(cb, ctx, "prepare", 0.5, 0, totalBytes, 0, 0, 0, 0, 0, 0,
             "不封盘写入测试：Track %u LBA 0x%X..0x%X (%u MiB, %ux, %s)",
             ti.trackNo, startLba, endLba, mib, speedX,
             actuallyStreamW12 ? "WRITE(12) Stream=1" : "WRITE(10)");

    excl_set_streaming(&h, startLba, endLba, readKbps, writeKbps, NULL);

    uint8_t wbuf[MAX_CHUNK_BYTES];
    CC_SHA256_CTX wSha;
    CC_SHA256_Init(&wSha);
    uint32_t totalClusters = totalSectors / chunkSectors;
    uint32_t chunkBytes = chunkSectors * SECTOR_SIZE;
    double t0 = now_sec();
    double lastRep = t0;
    uint32_t lastRepC = 0;

    for (uint32_t c = 0; c < totalClusters; c++) {
        if (cancelFlag && *cancelFlag) {
            res->canceled = true;
            res->code = 1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "用户中止了写入测试。");
            excl_sync_cache(&h, NULL);
            goto cleanup;
        }
        uint32_t lba = startLba + c * chunkSectors;
        for (uint32_t s = 0; s < chunkSectors; s++) {
            fill_sector_pattern(wbuf + s * SECTOR_SIZE, lba + s, seed);
        }
        CC_SHA256_Update(&wSha, wbuf, chunkBytes);

        double ct0 = now_sec();
        SCSIRes wr;
        int retries = 0;
        while (true) {
            if (actuallyStreamW12) {
                uint8_t cdb[12] = {0xAA, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x80, 0};
                put_be32(&cdb[2], lba);
                put_be32(&cdb[6], chunkSectors);
                wr = scsi_exec(&h, cdb, 12, wbuf, chunkBytes, kSCSIDataTransfer_FromInitiatorToTarget, 240000);
            } else {
                uint8_t cdb[10] = {0x2A, 0, 0, 0, 0, 0, 0, 0, 0, 0};
                put_be32(&cdb[2], lba);
                put_be16(&cdb[7], (uint16_t)chunkSectors);
                wr = scsi_exec(&h, cdb, 10, wbuf, chunkBytes, kSCSIDataTransfer_FromInitiatorToTarget, 240000);
            }
            if (wr.ok) break;
            if (is_retryable_write_err(&wr) && retries < 1200) {
                res->lwipRetries++;
                retries++;
                usleep(50000);
                continue;
            }
            double elapsed = now_sec() - ct0;
            snprintf(res->errorMsg, sizeof(res->errorMsg),
                     "测试写入失败 @ LBA 0x%X: status=0x%02x xfer=%llu elapsed=%.1fs Sense %X/%02X/%02X (kr=0x%08x)",
                     lba, (unsigned)wr.status, (unsigned long long)wr.transferred, elapsed,
                     wr.sk, wr.asc, wr.ascq, wr.kr);
            res->code = -10;
            excl_sync_cache(&h, NULL);
            goto cleanup;
        }
        double cms = (now_sec() - ct0) * 1000.0;
        if (c > 0 && cms > res->steadyMaxClusterMs) res->steadyMaxClusterMs = cms;
        res->sectorsWritten = (c + 1) * chunkSectors;

        double now = now_sec();
        if (now - lastRep >= 0.4 || c + 1 == totalClusters) {
            uint64_t doneBytes = (uint64_t)(c + 1) * chunkBytes;
            double segMB = (double)(c + 1 - lastRepC) * chunkBytes / (1024.0 * 1024.0);
            double curMB = (now - lastRep > 0.01) ? (segMB / (now - lastRep)) : 0.0;
            double avgMB = ((double)doneBytes / (1024.0 * 1024.0)) / (now - t0 > 0.01 ? now - t0 : 0.01);
            emit_log(cb, ctx, "write", (double)(c + 1) / totalClusters, doneBytes, totalBytes,
                     curMB, avgMB, curMB / baseMB, res->steadyMaxClusterMs, res->lwipRetries, 0, NULL);
            lastRep = now;
            lastRepC = c + 1;
        }
    }

    res->writeSec = now_sec() - t0;
    res->avgWriteMBps = ((double)mib) / (res->writeSec > 0.01 ? res->writeSec : 0.01);
    uint8_t wDigest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(wDigest, &wSha);
    hex_sha256(wDigest, res->writeSha256);

    double st0 = now_sec();
    SCSIRes syncR;
    if (!excl_sync_cache(&h, &syncR)) {
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "SYNCHRONIZE CACHE 失败：status=0x%02x xfer=%llu Sense %X/%02X/%02X (kr=0x%08x)",
                 (unsigned)syncR.status, (unsigned long long)syncR.transferred,
                 syncR.sk, syncR.asc, syncR.ascq, syncR.kr);
        res->code = -11;
        goto cleanup;
    }
    res->syncSec = now_sec() - st0;

    bool ok = run_verify_pipeline(
        &h, startLba, totalSectors, totalBytes, chunkSectors, info.isBD, info.isDVD,
        true, NULL, true, seed, wDigest, cancelFlag, cb, ctx, res);
    res->passed = ok;
    res->code = ok ? 0 : (res->canceled ? 1 : -13);

    SLTrackInfo tiAfter;
    if (excl_read_track_info(&h, lastTrack, &tiAfter)) {
        res->newNwa = tiAfter.nwa;
        res->freeAfter = tiAfter.freeBlocks;
    }

cleanup:
    bd_close(&h);
    end_sleep_guard(guard);
    if (res->code == 0) {
        emit_log(cb, ctx, "done", 1.0, totalBytes, totalBytes, 0, res->avgWriteMBps, 0,
                 res->steadyMaxClusterMs, res->lwipRetries, 0,
                 "写入测试 100%% 通过（不封盘）：写 %.2f MB/s，验 %.2f MB/s，剩余 %.2f GiB。",
                 res->avgWriteMBps, res->avgReadMBps, (double)res->freeAfter * 2048.0 / 1073741824.0);
    } else if (!res->canceled && res->errorMsg[0]) {
        emit_log(cb, ctx, "error", 0, 0, totalBytes, 0, 0, 0, 0, res->lwipRetries, 1, "%s", res->errorMsg);
    }
    return res->code;
}

int sl_verify_sectors(
    uint32_t startLba,
    uint32_t totalSectors,
    const char *compareIsoPath,
    bool runHardwareVerify,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "未检测到光盘。");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    FILE *fp = NULL;
    uint64_t expectedBytes = (uint64_t)totalSectors * SECTOR_SIZE;
    if (compareIsoPath && compareIsoPath[0]) {
        struct stat st;
        if (stat(compareIsoPath, &st) != 0 || st.st_size <= 0) {
            res->code = -1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "无法读取对照 ISO 文件。");
            return res->code;
        }
        fp = fopen(compareIsoPath, "rb");
        if (!fp) {
            res->code = -1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "打开对照 ISO 文件失败。");
            return res->code;
        }
        expectedBytes = (uint64_t)st.st_size;
        totalSectors = (uint32_t)((expectedBytes + SECTOR_SIZE - 1) / SECTOR_SIZE);
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        if (fp) fclose(fp);
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, expectedBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    uint32_t chunkSectors = info.isBD ? 32 : 16;
    res->startLba = startLba;
    res->bytesProcessed = expectedBytes;
    bool ok = run_verify_pipeline(
        &h, startLba, totalSectors, expectedBytes, chunkSectors, info.isBD, info.isDVD,
        runHardwareVerify, fp, false, 0, NULL, cancelFlag, cb, ctx, res);

    res->passed = ok;
    res->code = ok ? 0 : (res->canceled ? 1 : -13);
    if (fp) fclose(fp);
    bd_close(&h);
    end_sleep_guard(guard);

    if (res->code == 0) {
        emit_log(cb, ctx, "done", 1.0, expectedBytes, expectedBytes, 0, res->avgReadMBps, 0, 0, 0, 0,
                 "扇区校验完成：0 错误，SHA-256=%s", res->readSha256);
    } else if (!res->canceled && !res->errorMsg[0]) {
        snprintf(res->errorMsg, sizeof(res->errorMsg), "校验发现错误：verify=%u read=%u data=%u",
                 res->verifyErrors, res->readErrors, res->dataErrors);
        emit_log(cb, ctx, "error", 0, 0, expectedBytes, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
    }
    return res->code;
}

bool sl_eject_drive(char *errBuf, size_t errBufSz) {
    BDHandle h;
    if (!bd_open(&h, true, errBuf, errBufSz)) {
        bd_close(&h);
        return false;
    }
    // PREVENT ALLOW MEDIUM REMOVAL (0x1E) allow=0
    uint8_t cdbAllow[6] = {0x1E, 0, 0, 0, 0, 0};
    scsi_exec(&h, cdbAllow, 6, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 5000);
    // START STOP UNIT (0x1B) LoEj=1, Start=0
    uint8_t cdbEject[6] = {0x1B, 0, 0, 0, 0x02, 0};
    SCSIRes r = scsi_exec(&h, cdbEject, 6, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 15000);
    bd_close(&h);
    if (!r.ok) {
        if (errBuf) snprintf(errBuf, errBufSz, "退盘失败 (Sense %X/%02X/%02X)。", r.sk, r.asc, r.ascq);
        return false;
    }
    return true;
}

// Poll REQUEST SENSE (0x03) progress indicator (bytes 15..17, SKSV bit 0x80) until TEST UNIT READY succeeds
static bool excl_poll_progress(BDHandle *h, const char *phase, double maxWaitSec,
                               volatile int *cancelFlag, SLProgressCallback cb, void *ctx, SCSIRes *lastRes) {
    double t0 = now_sec();
    double deadline = t0 + maxWaitSec;
    uint8_t tur[6] = {0x00, 0, 0, 0, 0, 0};
    uint8_t rs[6] = {0x03, 0, 0, 0, 18, 0};
    uint8_t senseBuf[18];

    while (now_sec() < deadline) {
        if (cancelFlag && *cancelFlag) return false;
        SCSIRes r = scsi_exec(h, tur, 6, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 15000);
        if (lastRes) *lastRes = r;
        if (r.ok) {
            emit_log(cb, ctx, phase, 1.0, 100, 100, 0, 0, 0, 0, 0, 0, NULL);
            return true;
        }
        if (r.status == kSCSITaskStatus_CHECK_CONDITION && r.sk == 0x06) {
            usleep(250000);
            continue;
        }
        if (is_drive_busy_sense(&r)) {
            memset(senseBuf, 0, sizeof(senseBuf));
            SCSIRes rr = scsi_exec(h, rs, 6, senseBuf, sizeof(senseBuf),
                                   kSCSIDataTransfer_FromTargetToInitiator, 5000);
            double frac = 0.0;
            if (rr.ok && (senseBuf[15] & 0x80)) {
                uint16_t rawProg = be16(&senseBuf[16]);
                frac = (double)rawProg / 65536.0;
            } else {
                double elapsed = now_sec() - t0;
                frac = elapsed / (elapsed + 25.0);
            }
            emit_log(cb, ctx, phase, frac, (uint64_t)(frac * 1000.0), 1000, 0, 0, 0, 0, 0, 0, NULL);
            usleep(500000);
            continue;
        }
        return false;
    }
    return false;
}

int sl_rip_to_iso(
    const char *outIsoPath,
    uint32_t startLba,
    uint32_t totalSectors,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    if (!outIsoPath || !outIsoPath[0] || totalSectors == 0) {
        res->code = -1;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "无效的镜像输出路径或扇区数。");
        return res->code;
    }

    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "未检测到光盘。");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    FILE *fp = fopen(outIsoPath, "wb");
    if (!fp) {
        res->code = -3;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "无法创建目标镜像文件：%s", outIsoPath);
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        fclose(fp);
        unlink(outIsoPath);
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    uint32_t chunkSectors = info.isBD ? 32 : 16;
    uint64_t totalBytes = (uint64_t)totalSectors * SECTOR_SIZE;
    double baseMB = speed_base_mbps(info.isBD, info.isDVD);
    res->startLba = startLba;
    res->bytesProcessed = totalBytes;

    emit_log(cb, ctx, "rip", 0.0, 0, totalBytes, 0, 0, 0, 0, 0, 0,
             "开始原盘提取为镜像：LBA 0x%X (+%u 扇区，%.2f MiB)",
             startLba, totalSectors, (double)totalBytes / 1048576.0);

    uint8_t buf[MAX_CHUNK_BYTES];
    CC_SHA256_CTX sha;
    CC_SHA256_Init(&sha);
    double t0 = now_sec(), lastRep = t0;
    uint32_t lastOff = 0;

    for (uint32_t off = 0; off < totalSectors; ) {
        if (cancelFlag && *cancelFlag) {
            res->canceled = true;
            res->code = 1;
            snprintf(res->errorMsg, sizeof(res->errorMsg), "用户取消了原盘镜像提取。");
            break;
        }
        uint32_t n = (totalSectors - off >= chunkSectors) ? chunkSectors : (totalSectors - off);
        uint32_t lba = startLba + off;
        uint8_t cdb[10] = {0x28, 0, 0, 0, 0, 0, 0, 0, 0, 0};
        put_be32(&cdb[2], lba);
        put_be16(&cdb[7], (uint16_t)n);

        SCSIRes rr = scsi_exec(&h, cdb, 10, buf, (uint64_t)n * SECTOR_SIZE,
                               kSCSIDataTransfer_FromTargetToInitiator, 30000);
        if (!rr.ok || rr.transferred != (uint64_t)n * SECTOR_SIZE) {
            res->readErrors++;
            snprintf(res->errorMsg, sizeof(res->errorMsg),
                     "读取扇区失败 @ LBA 0x%X: Sense %X/%02X/%02X", lba, rr.sk, rr.asc, rr.ascq);
            res->code = -10;
            emit_log(cb, ctx, "error", (double)off / totalSectors, (uint64_t)off * SECTOR_SIZE,
                     totalBytes, 0, 0, 0, 0, 0, res->readErrors, "[SCSI ERR] %s", res->errorMsg);
            break;
        }
        if (fwrite(buf, 1, (size_t)n * SECTOR_SIZE, fp) != (size_t)n * SECTOR_SIZE) {
            snprintf(res->errorMsg, sizeof(res->errorMsg), "写入本地镜像文件失败（请检查磁盘空间）。");
            res->code = -11;
            break;
        }
        CC_SHA256_Update(&sha, buf, (CC_LONG)(n * SECTOR_SIZE));
        off += n;
        res->sectorsWritten = off;

        double now = now_sec();
        if (now - lastRep >= 0.4 || off == totalSectors) {
            double segMB = (double)(off - lastOff) * SECTOR_SIZE / 1048576.0;
            double curMB = (now - lastRep > 0.01) ? (segMB / (now - lastRep)) : 0.0;
            double avgMB = ((double)off * SECTOR_SIZE / 1048576.0) / (now - t0 > 0.01 ? now - t0 : 0.01);
            emit_log(cb, ctx, "rip", (double)off / totalSectors, (uint64_t)off * SECTOR_SIZE, totalBytes,
                     curMB, avgMB, curMB / baseMB, 0, 0, res->readErrors, NULL);
            lastRep = now;
            lastOff = off;
        }
    }

    fclose(fp);
    bd_close(&h);
    end_sleep_guard(guard);

    res->readSec = now_sec() - t0;
    res->avgReadMBps = ((double)res->sectorsWritten * SECTOR_SIZE / 1048576.0) /
                       (res->readSec > 0.01 ? res->readSec : 0.01);
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &sha);
    hex_sha256(digest, res->readSha256);
    snprintf(res->writeSha256, sizeof(res->writeSha256), "%s", res->readSha256);

    if (res->code == 0 && res->readErrors == 0 && !res->canceled) {
        res->passed = true;
        res->shaMatch = true;
        emit_log(cb, ctx, "done", 1.0, totalBytes, totalBytes, 0, res->avgReadMBps,
                 res->avgReadMBps / baseMB, 0, 0, 0,
                 "镜像提取完成：%.2f MiB，均速 %.2f MB/s，SHA-256=%s",
                 (double)totalBytes / 1048576.0, res->avgReadMBps, res->readSha256);
    } else {
        unlink(outIsoPath);
    }
    return res->code;
}

int sl_blank_rewritable(
    bool fullErase,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "未检测到光盘。");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    bool isRewritableProfile = (info.profile == 0x000A || info.profile == 0x0013 || info.profile == 0x0014 ||
                                info.profile == 0x001A || info.profile == 0x0043 || info.erasable);
    if (!isRewritableProfile) {
        res->code = -3;
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "当前光盘为一次性写入介质（%s），硬件不支持擦除；仅 CD-RW / DVD±RW / BD-RE 支持擦除或格式化。",
                 info.profileName);
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    double t0 = now_sec();
    SCSIRes r;
    bool ok = false;
    const char *verb;
    if (info.profile == 0x0043) {
        verb = fullErase ? "完整格式化（保留备用区）" : "完整格式化（不保留备用区）";
    } else if (info.profile == 0x001A) {
        verb = "格式化（Basic Format）";
    } else {
        verb = fullErase ? "完全抹除" : "快速擦除";
    }

    if (info.profile == 0x000A || info.profile == 0x0013 || info.profile == 0x0014) {
        // CD-RW / DVD-RW: MMC BLANK (0xA1), IMMED=1 (0x10) | BlankingType (0x01=Minimal, 0x00=All)
        uint8_t btype = fullErase ? 0x00 : 0x01;
        emit_log(cb, ctx, "erase", 0.02, 0, 1000, 0, 0, 0, 0, 0, 0,
                 "对 %s 执行%s（MMC BLANK 0xA1 type=0x%02X）…",
                 info.profileName, verb, btype);
        uint8_t cdb[12] = {0xA1, (uint8_t)(0x10 | btype), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
        r = scsi_exec(&h, cdb, 12, NULL, 0, kSCSIDataTransfer_NoDataTransfer, 60000);
        if (r.ok) {
            ok = excl_poll_progress(&h, "erase", fullErase ? 3600.0 : 300.0, cancelFlag, cb, ctx, &r);
        }
    } else {
        // BD-RE (0x0043) / DVD+RW (0x001A): MMC FORMAT UNIT (0x04), FmtData=1 (0x11), IMMED=1
        uint8_t fmtType = (info.profile == 0x0043) ? (fullErase ? 0x30 : 0x31) : 0x26;
        emit_log(cb, ctx, "erase", 0.02, 0, 1000, 0, 0, 0, 0, 0, 0,
                 "对 %s 执行%s（MMC FORMAT UNIT 0x04 type=0x%02X）…",
                 info.profileName, verb, fmtType);
        uint8_t flist[12] = {0, 0x02, 0, 8, 0, 0, 0, 0, (uint8_t)(fmtType << 2), 0, 0, 0};
        if (info.profile == 0x001A) {
            // DVD+RW full format descriptor: NumberOfBlocks = 0xFFFFFFFF
            flist[4] = 0xFF; flist[5] = 0xFF; flist[6] = 0xFF; flist[7] = 0xFF;
        }
        uint8_t cdb[6] = {0x04, 0x11, 0, 0, 0, 0};
        r = scsi_exec(&h, cdb, 6, flist, sizeof(flist), kSCSIDataTransfer_FromInitiatorToTarget, 60000);
        if (!r.ok && r.sk == 0x05) {
            // Fallback to Format Type 0x00 (Full Format default capacity)
            memset(flist, 0, sizeof(flist));
            flist[1] = 0x02; flist[3] = 8;
            r = scsi_exec(&h, cdb, 6, flist, sizeof(flist), kSCSIDataTransfer_FromInitiatorToTarget, 60000);
        }
        if (r.ok) {
            ok = excl_poll_progress(&h, "erase", fullErase ? 5400.0 : 600.0, cancelFlag, cb, ctx, &r);
        }
    }

    res->writeSec = now_sec() - t0;
    bd_close(&h);
    end_sleep_guard(guard);

    if (ok) {
        res->passed = true;
        res->code = 0;
        emit_log(cb, ctx, "done", 1.0, 100, 100, 0, 0, 0, 0, 0, 0,
                 "可擦写光盘处理完成（%s，耗时 %.1fs），可重新刻录。",
                 verb, res->writeSec);
    } else if (cancelFlag && *cancelFlag) {
        res->canceled = true;
        res->code = 1;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "用户中止了等待（光驱后台擦除可能仍在继续）。");
    } else {
        res->code = -14;
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "擦除/格式化失败：Sense %X/%02X/%02X (kr=0x%08x)", r.sk, r.asc, r.ascq, r.kr);
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
    }
    return res->code;
}

int sl_close_disc(
    bool finalizeDisc,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
) {
    memset(res, 0, sizeof(*res));
    (void)cancelFlag;
    SLDriveInfo info;
    if (!sl_probe_drive(&info) || !info.found || !info.hasMedia) {
        res->code = -2;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "%s",
                 info.errorMsg[0] ? info.errorMsg : "未检测到光盘。");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }
    if (info.discStatus == 2) {
        res->code = -3;
        snprintf(res->errorMsg, sizeof(res->errorMsg), "该光盘已经封盘为只读，无需再次封盘。");
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    IOPMAssertionID guard = begin_sleep_guard();
    BDHandle h;
    if (!bd_open(&h, true, res->errorMsg, sizeof(res->errorMsg))) {
        end_sleep_guard(guard);
        bd_close(&h);
        res->code = -6;
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
        return res->code;
    }

    double t0 = now_sec();
    SCSIRes r;
    emit_log(cb, ctx, "close", 0.2, 0, 100, 0, 0, 0, 0, 0, 0, "正在同步光驱缓存…");
    excl_sync_cache(&h, NULL);

    if (info.activeTrackNo > 0) {
        emit_log(cb, ctx, "close", 0.45, 0, 100, 0, 0, 0, 0, 0, 0,
                 "关闭当前轨道 Track %u (0x5B func=0x01)…", info.activeTrackNo);
        excl_close_track_session(&h, 0x01, (uint16_t)info.activeTrackNo, &r);
    }

    bool ok = false;
    if (finalizeDisc) {
        emit_log(cb, ctx, "close", 0.7, 0, 100, 0, 0, 0, 0, 0, 0, "正在永久封盘为只读光盘…");
        ok = excl_close_track_session(&h, 0x06, 0, &r);
        if (!ok) ok = excl_close_track_session(&h, 0x05, 0, &r);
        if (!ok) ok = excl_close_track_session(&h, 0x02, 0, &r);
    } else {
        emit_log(cb, ctx, "close", 0.7, 0, 100, 0, 0, 0, 0, 0, 0, "正在关闭当前会话（保留盘片可追加）…");
        ok = excl_close_track_session(&h, 0x02, 0, &r);
    }

    res->closeSec = now_sec() - t0;
    bd_close(&h);
    end_sleep_guard(guard);

    if (ok) {
        res->passed = true;
        res->code = 0;
        emit_log(cb, ctx, "done", 1.0, 100, 100, 0, 0, 0, 0, 0, 0,
                 "%s完成（耗时 %.1fs），重新推回光盘即可正常读取。",
                 finalizeDisc ? "永久封盘" : "关闭会话", res->closeSec);
    } else {
        res->code = -12;
        snprintf(res->errorMsg, sizeof(res->errorMsg),
                 "封盘/关会话失败：Sense %X/%02X/%02X (kr=0x%08x)", r.sk, r.asc, r.ascq, r.kr);
        emit_log(cb, ctx, "error", 0, 0, 0, 0, 0, 0, 0, 0, 1, "%s", res->errorMsg);
    }
    return res->code;
}
