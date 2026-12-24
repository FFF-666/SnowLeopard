// SCSIEngine.h — SnowLeopard (雪豹) native macOS IOKit SCSITaskUserClient burning, ripping, blanking & verification engine
#ifndef SNOW_LEOPARD_SCSI_ENGINE_H
#define SNOW_LEOPARD_SCSI_ENGINE_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint16_t trackNo;
    uint16_t sessionNo;
    bool damage;
    bool blank;
    bool rt;
    bool nwaValid;
    bool lraValid;
    uint32_t startAddr;
    uint32_t nwa;
    uint32_t freeBlocks;
    uint32_t packetSize;
    uint32_t trackSize;
    uint32_t lra;
} SLTrackInfo;

typedef struct {
    bool found;
    bool hasMedia;
    char errorMsg[256];
    char vendor[16];
    char product[32];
    char revision[16];
    char bsdName[64];
    uint16_t profile;
    char profileName[32];
    bool isBD;
    bool isDVD;
    bool isCD;
    uint8_t discStatus;         // 0=Empty, 1=Appendable, 2=Finalized, 3=Other
    uint8_t lastSessionStatus;  // 0=Empty, 1=Incomplete, 2=Reserved, 3=Complete
    bool erasable;
    uint16_t numSessions;
    uint16_t lastTrack;
    uint32_t speedCount;
    uint32_t writeSpeedsKbps[8];
    uint32_t maxReadKbps;
    uint32_t trackCount;
    SLTrackInfo tracks[32];
    uint32_t activeTrackNo;
    uint32_t activeNwa;
    uint32_t activeFreeBlocks;
    uint32_t activePacketSize;
    uint32_t totalBlocks;
    uint32_t usedBlocks;
    bool canWrite;
} SLDriveInfo;

typedef struct {
    int code;                   // 0 = PASS, 1 = CANCELED, <0 / >1 = ERROR
    bool passed;
    bool canceled;
    bool shaMatch;
    uint32_t startLba;
    uint32_t sectorsWritten;
    uint64_t bytesProcessed;
    uint32_t newNwa;
    uint32_t freeAfter;
    uint32_t lwipRetries;
    uint32_t verifyErrors;
    uint32_t readErrors;
    uint32_t dataErrors;
    double writeSec;
    double syncSec;
    double closeSec;
    double verifySec;
    double readSec;
    double avgWriteMBps;
    double avgVerifyMBps;
    double avgReadMBps;
    double steadyMaxClusterMs;
    char writeSha256[65];
    char readSha256[65];
    char errorMsg[512];
} SLBurnResult;

typedef void (*SLProgressCallback)(
    void *ctx,
    const char *phase,      // "prepare", "write", "sync", "close", "verify", "readback", "erase", "rip", "done", "error"
    double fraction,        // 0.0 .. 1.0
    uint64_t bytesDone,
    uint64_t bytesTotal,
    double curMBps,
    double avgMBps,
    double speedX,
    double maxClusterMs,
    uint32_t lwipRetries,
    uint32_t errorCount,
    const char *message     // optional log line (NULL if progress-only)
);

// Non-exclusive probe: safe while disc is mounted in Finder (does NOT unmount!)
bool sl_probe_drive(SLDriveInfo *out);

// Burn an ISO image file directly via IOKit SCSITaskUserClient (bypasses DiscRecording)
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
);

// Non-finalizing sequential append write+verify test (for A/B testing on appendable media)
int sl_write_test(
    uint32_t mib,
    uint32_t speedX,
    bool useStreamW12,
    uint64_t seed,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
);

// Raw sector verification scan (optional hardware VERIFY(10) + full READ(10) SHA-256 & optional ISO compare)
int sl_verify_sectors(
    uint32_t startLba,
    uint32_t totalSectors,
    const char *compareIsoPath,
    bool runHardwareVerify,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
);

// Rip optical disc sectors directly into a standard .iso image file with streaming SHA-256
int sl_rip_to_iso(
    const char *outIsoPath,
    uint32_t startLba,
    uint32_t totalSectors,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
);

// Erase / format rewritable media (CD-RW / DVD-RW via BLANK 0xA1; DVD+RW / BD-RE via FORMAT UNIT 0x04)
int sl_blank_rewritable(
    bool fullErase,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
);

// Manual close session (keep appendable) or finalize disc (read-only) rescue command (0x5B)
int sl_close_disc(
    bool finalizeDisc,
    volatile int *cancelFlag,
    SLProgressCallback cb,
    void *ctx,
    SLBurnResult *res
);

// Eject optical tray cleanly
bool sl_eject_drive(char *errBuf, size_t errBufSz);

#ifdef __cplusplus
}
#endif

#endif // SNOW_LEOPARD_SCSI_ENGINE_H
