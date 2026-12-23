#include <IOKit/graphics/IOGraphicsLib.h>
#include <IOKit/graphics/IOGraphicsTypes.h>
#include <CoreFoundation/CoreFoundation.h>

/* 读取内屏亮度，返回 0~1；读不到返回 -1。公开 IOKit 函数，非私有接口。 */
double island_read_brightness(void) {
    io_iterator_t it = 0;
    io_service_t s = 0;
    double result = -1.0;
    CFMutableDictionaryRef m = IOServiceMatching("IODisplayConnect");
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return -1.0;
    while ((s = IOIteratorNext(it)) != 0) {
        float b = -1.0f;
        if (IODisplayGetFloatParameter(s, kNilOptions, CFSTR(kIODisplayBrightnessKey), &b) == KERN_SUCCESS) {
            result = (double)b;
            IOObjectRelease(s);
            break;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return result;
}
