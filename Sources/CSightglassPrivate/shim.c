#include "SightglassPrivate.h"
// This target only carries declarations.
_Static_assert(sizeof(SMCParamStruct) == 80, "SMCParamStruct must be 80 bytes");

// ---------------------------------------------------------------- NVMe SMART (public SDK)
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <string.h>

int sg_nvme_smart_read(io_service_t service, sg_nvme_health *out) {
    if (service == 0 || out == NULL) return -1;
    memset(out, 0, sizeof(*out));
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID,
                                                         kIOCFPlugInInterfaceID, &plugin, &score);
    if (kr != KERN_SUCCESS || plugin == NULL) return (int)kr ? (int)kr : -2;
    IONVMeSMARTInterface **smart = NULL;
    HRESULT hr = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart);
    int result = -3;
    if (hr == S_OK && smart != NULL) {
        NVMeSMARTData data;
        memset(&data, 0, sizeof(data));
        IOReturn r = (*smart)->SMARTReadData(smart, &data);
        if (r == kIOReturnSuccess) {
            out->critical_warning = data.CRITICAL_WARNING;
            out->temperature_kelvin = data.TEMPERATURE;
            out->available_spare = data.AVAILABLE_SPARE;
            out->available_spare_threshold = data.AVAILABLE_SPARE_THRESHOLD;
            out->percentage_used = data.PERCENTAGE_USED;
            out->data_units_read = data.DATA_UNITS_READ[0];
            out->data_units_written = data.DATA_UNITS_WRITTEN[0];
            out->power_cycles = data.POWER_CYCLES[0];
            out->power_on_hours = data.POWER_ON_HOURS[0];
            out->unsafe_shutdowns = data.UNSAFE_SHUTDOWNS[0];
            out->media_errors = data.MEDIA_ERRORS[0];
            result = 0;
        } else {
            result = (int)r;
        }
        (*smart)->Release(smart);
    }
    IODestroyPlugInInterface(plugin);
    return result;
}
