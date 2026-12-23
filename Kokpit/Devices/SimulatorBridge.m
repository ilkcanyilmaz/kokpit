#import "SimulatorBridge.h"
#import <dlfcn.h>
#import <mach/mach.h>

// Çatıların kullanılan parçaları. `objc_msgSend` çağrısını dönüştürmek `init` ailesinde ARC'ı yanıltır; bu yüzden bildirilir.
@interface NSObject (KPSimulatorKit)
+ (nullable id)sharedServiceContextForDeveloperDir:(NSString *)directory error:(NSError **)error;
- (nullable id)defaultDeviceSetWithError:(NSError **)error;
- (instancetype)initWithDevice:(id)device screenID:(unsigned)screen;
- (instancetype)initWithDevice:(id)device error:(NSError **)error;
- (mach_port_t)lookup:(NSString *)name error:(NSError **)error;
- (void)sendWithMessage:(void *)message freeWhenDone:(BOOL)free completionQueue:(dispatch_queue_t)queue completion:(void (^)(NSError *_Nullable))completion;
- (BOOL)setHardwareKeyboardEnabled:(BOOL)enabled keyboardType:(unsigned char)type error:(NSError **)error;
@end

// SimDisplayView'in yalnızca Swift'ten görünen yöntemleri, Swift çağrı kuralıyla.
#define KP_SWIFT __attribute__((swiftcall))
#define KP_SELF __attribute__((swift_context))
typedef KP_SWIFT void (*KPConnect)(void *screen, void *inputs, KP_SELF void *view, __attribute__((swift_error_result)) void **error);
typedef KP_SWIFT void (*KPDisconnect)(void *block, void *context, KP_SELF void *view);
typedef KP_SWIFT void (*KPSetBool)(bool value, KP_SELF void *view);
typedef KP_SWIFT void (*KPSetRotation)(void *measurement, KP_SELF void *view);
typedef KP_SWIFT void (*KPAllInputs)(__attribute__((swift_indirect_result)) void *result);

static struct {
    KPConnect connect;
    KPDisconnect disconnect;
    KPSetBool setChrome;
    KPSetRotation setRotation;
    KPAllInputs allInputs;
    void *(*button)(int source, int operation, int target);
    void *(*key)(int usage, int operation);
    void *(*touch)(const CGPoint *point, const CGPoint *second, uint32_t target, NSEventType type, uint64_t edge, CGSize size);
} kit;

static NSError *KPFailure(NSString *message) {
    return [NSError errorWithDomain:@"app.kokpit.simulator" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// Çatıları bir kez yükler. Eksik sembol varsa hiçbiri kullanılmaz.
static BOOL KPLoad(NSString *developerDir, NSError **error) {
    static BOOL loaded = NO;
    if (loaded) return YES;
    if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW)) {
        if (error) *error = KPFailure(@"CoreSimulator yüklenemedi. Xcode'u bir kez açıp kurulumunu tamamla.");
        return NO;
    }
    NSString *path = [[developerDir stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"SharedFrameworks/SimulatorKit.framework/SimulatorKit"];
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW);
    if (!handle) handle = dlopen([developerDir stringByAppendingPathComponent:@"Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"].fileSystemRepresentation, RTLD_NOW);
    if (!handle) {
        if (error) *error = KPFailure(@"Xcode'un SimulatorKit çatısı yüklenemedi.");
        return NO;
    }
    kit.connect = dlsym(handle, "$s12SimulatorKit14SimDisplayViewC7connect6screen6inputsyAA0C12DeviceScreenC_AC0j5InputI0VtKFTj");
    kit.disconnect = dlsym(handle, "$s12SimulatorKit14SimDisplayViewC10disconnect10completionyyycSg_tFTj");
    kit.setChrome = dlsym(handle, "$s12SimulatorKit14SimDisplayViewC16showDeviceChromeSbvsTj");
    kit.setRotation = dlsym(handle, "$s12SimulatorKit14SimDisplayViewC14deviceRotation10Foundation11MeasurementVySo11NSUnitAngleCGvsTj");
    kit.allInputs = dlsym(handle, "$s12SimulatorKit14SimDisplayViewC17ScreenInputDeviceV3allAEvgZ");
    kit.button = dlsym(handle, "IndigoHIDMessageForButton");
    kit.key = dlsym(handle, "IndigoHIDMessageForKeyboardArbitrary");
    kit.touch = dlsym(handle, "IndigoHIDMessageForMouseNSEvent");
    loaded = kit.connect && kit.disconnect && kit.setChrome && kit.setRotation && kit.allInputs && kit.button
        && NSClassFromString(@"SimulatorKit.SimDisplayView") && NSClassFromString(@"SimulatorKit.SimDeviceScreen")
        && NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient");
    if (!loaded && error) *error = KPFailure(@"Bu Xcode sürümünün simülatör ekranı Kokpit'in tanıdığından farklı.");
    return loaded;
}

@implementation KPSimulator {
    id _device;
    id _hid;
    BOOL _hidesHardwareKeyboard;
    NSInteger _degrees;
    NSHashTable<NSView *> *_views;
}

- (instancetype)initWithUDID:(NSUUID *)udid developerDir:(NSString *)developerDir error:(NSError **)error {
    self = [super init];
    _views = [NSHashTable weakObjectsHashTable];
    if (!self || !KPLoad(developerDir, error)) return nil;
    @try {
        id context = [NSClassFromString(@"SimServiceContext") sharedServiceContextForDeveloperDir:developerDir error:error];
        id set = [context defaultDeviceSetWithError:error];
        _device = [set valueForKey:@"devicesByUDID"][udid];
    } @catch (NSException *exception) {
        if (error) *error = KPFailure(exception.reason ?: exception.name);
        return nil;
    }
    if (!_device) {
        if (error && !*error) *error = KPFailure(@"Simülatör bulunamadı.");
        return nil;
    }
    return self;
}

- (id)hid {
    if (!_hid) _hid = [[NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient") alloc] initWithDevice:_device error:nil];
    return _hid;
}

- (NSView *)makeDisplayViewWithChrome:(BOOL)chrome error:(NSError **)error {
    @try {
        // Ana ekranın numarası cihaza göre değişir; ilk bulunan ekran alınır.
        id screen = nil;
        for (unsigned index = 0; index < 4 && !screen; index++) {
            screen = [[NSClassFromString(@"SimulatorKit.SimDeviceScreen") alloc] initWithDevice:_device screenID:index];
        }
        if (!screen) {
            if (error) *error = KPFailure(@"Simülatörün ekranı henüz hazır değil.");
            return nil;
        }
        NSView *view = [[NSClassFromString(@"SimulatorKit.SimDisplayView") alloc] initWithFrame:NSMakeRect(0, 0, 400, 860)];
        kit.setChrome(chrome, (__bridge void *)view);
        unsigned long inputs = 0;
        kit.allInputs(&inputs);
        void *failure = NULL;
        kit.connect((__bridge void *)screen, &inputs, (__bridge void *)view, &failure);
        if (failure) {
            if (error) *error = KPFailure(@"Simülatörün ekranına bağlanılamadı.");
            return nil;
        }
        [_views addObject:view];
        if (_degrees) [self turnView:view];
        return view;
    } @catch (NSException *exception) {
        if (error) *error = KPFailure(exception.reason ?: exception.name);
        return nil;
    }
}

- (void)disconnectDisplayView:(NSView *)view {
    [_views removeObject:view];
    @try { kit.disconnect(NULL, NULL, (__bridge void *)view); } @catch (NSException *exception) {}
}

- (void)press:(KPSimulatorButton)button {
    id hid = self.hid;
    dispatch_queue_t queue = dispatch_get_main_queue();
    void (^ignore)(NSError *) = ^(NSError *error) {};
    void *down = kit.button((int)button, 1, 0x33);
    if (!hid || !down) return;
    [hid sendWithMessage:down freeWhenDone:YES completionQueue:queue completion:ignore];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), queue, ^{
        void *up = kit.button((int)button, 2, 0x33);
        if (up) [hid sendWithMessage:up freeWhenDone:YES completionQueue:queue completion:ignore];
    });
}

- (void)toggleKeyboard {
    if (![_device respondsToSelector:@selector(setHardwareKeyboardEnabled:keyboardType:error:)]) return;
    _hidesHardwareKeyboard = !_hidesHardwareKeyboard;
    @try { [_device setHardwareKeyboardEnabled:!_hidesHardwareKeyboard keyboardType:0 error:nil]; } @catch (NSException *exception) {}
}

- (void)pressPaste {
    if (!kit.key) return;
    // USB HID kodları: sol ⌘ ve V.
    [self sendKey:0xE3 operation:1 after:0];
    [self sendKey:0x19 operation:1 after:40];
    [self sendKey:0x19 operation:2 after:90];
    [self sendKey:0xE3 operation:2 after:130];
}

- (void)pressReturn {
    if (!kit.key) return;
    [self sendKey:0x28 operation:1 after:0];
    [self sendKey:0x28 operation:2 after:50];
}

- (void)touchAt:(CGPoint)point type:(NSEventType)type {
    if (!kit.touch) return;
    // 0x32: ana ekranın dokunma yüzeyi.
    void *message = kit.touch(&point, NULL, 0x32, type, 0, CGSizeMake(1, 1));
    if (message) [self.hid sendWithMessage:message freeWhenDone:YES completionQueue:dispatch_get_main_queue() completion:^(NSError *error) {}];
}

- (void)sendKey:(int)usage operation:(int)operation after:(int64_t)milliseconds {
    id hid = self.hid;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, milliseconds * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        void *message = kit.key(usage, operation);
        if (message) [hid sendWithMessage:message freeWhenDone:YES completionQueue:dispatch_get_main_queue() completion:^(NSError *error) {}];
    });
}

/// Görünümü cihazın yönüne çevirir. Foundation.Measurement<UnitAngle>: birim nesnesi ve değer.
- (void)turnView:(NSView *)view {
    struct { void *unit; double value; } angle = { (void *)CFBridgingRetain(NSUnitAngle.degrees), (double)_degrees };
    kit.setRotation(&angle, (__bridge void *)view);
    [view invalidateIntrinsicContentSize];
    view.superview.superview.needsLayout = YES;
}

- (void)rotateTo:(NSInteger)degrees {
    // GraphicsServices yönleri: 1 dik, 2 ters, 3 ve 4 yatay.
    uint32_t orientation = degrees == 90 ? 3 : degrees == 180 ? 2 : degrees == 270 ? 4 : 1;
    mach_port_t port = MACH_PORT_NULL;
    @try { port = [_device lookup:@"PurpleWorkspacePort" error:nil]; } @catch (NSException *exception) {}
    if (port == MACH_PORT_NULL) return;
    uint8_t buffer[112] = {0};
    mach_msg_header_t *header = (void *)buffer;
    header->msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    header->msgh_size = 108;
    header->msgh_remote_port = port;
    header->msgh_id = 0x7B;
    *(uint32_t *)(buffer + 0x18) = 50 | 0x20000;
    *(uint32_t *)(buffer + 0x48) = 4;
    *(uint32_t *)(buffer + 0x4C) = orientation;
    if (mach_msg(header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, 108, 0, MACH_PORT_NULL, 1000, MACH_PORT_NULL) != KERN_SUCCESS) return;
    _degrees = degrees;
    for (NSView *view in _views.allObjects) [self turnView:view];
}

@end
