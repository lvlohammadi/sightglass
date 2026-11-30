// Declarations for system interfaces that have no public header.
// Every one of these is capability-checked at run time before the engine
// relies on it; see docs/capabilities.md for where each was verified.
// Nothing here is in the public macOS SDK headers except where noted.
#ifndef SIGHTGLASS_PRIVATE_H
#define SIGHTGLASS_PRIVATE_H

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h> // public: IOHIDEventSystemClientRef, ...CopyServices
#include <IOKit/hidsystem/IOHIDServiceClient.h>     // public: IOHIDServiceClientRef, ...CopyProperty
#include <mach/mach.h>

CF_IMPLICIT_BRIDGING_ENABLED

// ---------------------------------------------------------------- HID event system (private)
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEvent *IOHIDEventRef;

IOHIDEventSystemClientRef _Nullable IOHIDEventSystemClientCreate(CFAllocatorRef _Nullable allocator);
int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef _Nonnull client, CFDictionaryRef _Nonnull match);
IOHIDEventRef _Nullable IOHIDServiceClientCopyEvent(IOHIDServiceClientRef _Nonnull service, int64_t type,
                                                    int32_t options, int64_t timestamp);
double IOHIDEventGetFloatValue(IOHIDEventRef _Nonnull event, int32_t field);

// ---------------------------------------------------------------- IOReport (private, /usr/lib/libIOReport.dylib)
typedef struct __IOReportSubscription *IOReportSubscriptionRef; // CF object; imported as OpaquePointer

CFDictionaryRef _Nullable IOReportCopyAllChannels(uint64_t a, uint64_t b);
CFDictionaryRef _Nullable IOReportCopyChannelsInGroup(CFStringRef _Nullable group, CFStringRef _Nullable subgroup,
                                                      uint64_t a, uint64_t b, uint64_t c);
void IOReportMergeChannels(CFMutableDictionaryRef _Nonnull into, CFDictionaryRef _Nonnull from, CFTypeRef _Nullable unused);
IOReportSubscriptionRef _Nullable IOReportCreateSubscription(void *_Nullable a, CFMutableDictionaryRef _Nonnull desiredChannels,
                                                             CFMutableDictionaryRef _Nullable *_Nullable subbedChannels,
                                                             uint64_t channelID, CFTypeRef _Nullable b);
CFDictionaryRef _Nullable IOReportCreateSamples(IOReportSubscriptionRef _Nonnull sub, CFMutableDictionaryRef _Nullable subbedChannels,
                                                CFTypeRef _Nullable a);
CFDictionaryRef _Nullable IOReportCreateSamplesDelta(CFDictionaryRef _Nonnull prev, CFDictionaryRef _Nonnull current,
                                                     CFTypeRef _Nullable a);
CFStringRef _Nullable IOReportChannelGetGroup(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetSubGroup(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetChannelName(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportChannelGetUnitLabel(CFDictionaryRef _Nonnull channel);
uint64_t IOReportChannelGetChannelID(CFDictionaryRef _Nonnull channel);
int32_t IOReportChannelGetFormat(CFDictionaryRef _Nonnull channel); // 1 simple, 2 state, 3 histogram
int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef _Nonnull channel, int32_t index);
int32_t IOReportStateGetCount(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable IOReportStateGetNameForIndex(CFDictionaryRef _Nonnull channel, int32_t index);
int64_t IOReportStateGetResidency(CFDictionaryRef _Nonnull channel, int32_t index);
typedef int (^sg_ioreport_iterate_block)(CFDictionaryRef _Nonnull channel);
void IOReportIterate(CFDictionaryRef _Nonnull samples, sg_ioreport_iterate_block _Nonnull block);

// ---------------------------------------------------------------- NVMe SMART (public SDK: NVMeSMARTLibExternal.h)
/// The NVMe health log (NVM Express 1.0c, 5.10.1.2), copied out of the SDK's packed struct.
typedef struct {
    uint8_t critical_warning;
    uint16_t temperature_kelvin;
    uint8_t available_spare;
    uint8_t available_spare_threshold;
    uint8_t percentage_used;
    uint64_t data_units_read;     // thousands of 512-byte units
    uint64_t data_units_written;
    uint64_t power_cycles;
    uint64_t power_on_hours;
    uint64_t unsafe_shutdowns;
    uint64_t media_errors;
} sg_nvme_health;

/// Reads the health log of an NVMe block device whose registry entry has "NVMe SMART Capable".
/// 0 on success, otherwise the IOKit or COM error.
int sg_nvme_smart_read(io_service_t service, sg_nvme_health * _Nonnull out);

CF_IMPLICIT_BRIDGING_DISABLED

// ---------------------------------------------------------------- SMC (well-known user client struct)
typedef struct {
    uint8_t major, minor, build, reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType; // FourCC, e.g. 'flt '
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key; // FourCC
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8; // command: 5 read bytes, 8 key-from-index, 9 key info
    uint32_t data32;
    uint8_t bytes[32];
} SMCParamStruct; // sizeof == 80

// ---------------------------------------------------------------- Swift 6 helpers
// `mach_task_self_` is a mutable C global, which Swift 6 strict concurrency rejects.
static inline mach_port_t sg_mach_task_self(void) { return mach_task_self(); }


// ---------------------------------------------------------------- Responsible process (private, libsystem)
// The pid macOS holds responsible for `pid`: the app behind a helper, renderer or XPC service.
// Returns `pid` itself when it is its own responsible process, and 0 or a negative value on failure.
pid_t responsibility_get_pid_responsible_for_pid(pid_t pid);

#endif
