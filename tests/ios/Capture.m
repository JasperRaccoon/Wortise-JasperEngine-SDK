#import "Capture.h"
#import <objc/runtime.h>

static NSMutableArray *events;
static NSDictionary *result;
static NSInteger pauses;
static uint64_t serial;

JasperNativeCall *testCall(NSDictionary *request) {
    result = @{};
    return [[JasperNativeCall alloc] initWithId:++serial plugin:@"Wortise" method:@"invoke" args:@[request]];
}
NSDictionary *testResult(void) { return result; }
NSArray *testEvents(void) { return events ?: @[]; }
NSInteger testBalance(void) { return pauses; }

NSInteger testDelegates(Class cls) {
    NSInteger count = 0;
    unsigned int protocolCount = 0;
    Protocol * __unsafe_unretained *protocols = class_copyProtocolList(cls, &protocolCount);
    for (unsigned int index = 0; index < protocolCount; index++) {
        Protocol *protocol = protocols[index];
        for (int required = 0; required <= 1; ++required) {
            unsigned int n = 0;
            struct objc_method_description *methods = protocol_copyMethodDescriptionList(protocol, required, YES, &n);
            for (unsigned int i = 0; i < n; ++i) {
                if (!class_getInstanceMethod(cls, methods[i].name)) {
                    free(methods);
                    free(protocols);
                    return -1;
                }
                count++;
            }
            free(methods);
        }
    }
    free(protocols);
    return count;
}

void jasperNativeBridgeComplete(uint64_t callId, id value, NSString *code, NSString *message) {
    NSCAssert(callId == serial && result.count == 0, @"Unexpected completion");
    result = code ? @{@"code": code} : @{@"value": value ?: NSNull.null};
}
void jasperNativeBridgeEmit(NSString *plugin, NSString *channel, id payload) {
    NSCAssert([plugin isEqualToString:@"Wortise"] && [channel isEqualToString:@"event"], @"Wrong channel");
    NSCAssert([NSJSONSerialization isValidJSONObject:payload], @"Invalid event");
    if (!events) events = [NSMutableArray array];
    [events addObject:payload];
}
void jasperNativeBridgePause(BOOL pause) { pauses += pause ? 1 : -1; }
void jasperNativeBridgePost(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }
void jasperNativeBridgeForget(uint64_t callId) { }
