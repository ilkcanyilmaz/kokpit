#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KPSimulatorButton) {
    KPSimulatorButtonHome = 0,
    KPSimulatorButtonLock = 1,
};

/// Açık bir iOS simülatörünün ekranını ve girdilerini Kokpit'in içine taşır.
///
/// Xcode'un kendi SimulatorKit ve CoreSimulator çatıları çalışma anında yüklenir; ikisinin de herkese açık bir arayüzü
/// yoktur. Bir sembol bulunamazsa (Xcode değişmişse) hata döner ve uygulama çalışmayı sürdürür.
NS_SWIFT_UI_ACTOR
@interface KPSimulator : NSObject

/// - developerDir: `xcode-select -p` çıktısı.
- (nullable instancetype)initWithUDID:(NSUUID *)udid developerDir:(NSString *)developerDir error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;

/// Ekranı canlı çizen, fare ve klavyeyi cihaza ileten görünüm. Çerçevesi boyutuna göre ölçeklenir.
- (nullable NSView *)makeDisplayViewWithChrome:(BOOL)chrome error:(NSError **)error NS_SWIFT_NAME(makeView(chrome:));
- (void)disconnectDisplayView:(NSView *)view NS_SWIFT_NAME(disconnect(_:));

- (void)press:(KPSimulatorButton)button;
/// Ekran klavyesini gösterir ya da gizler.
- (void)toggleKeyboard;
/// Saat yönünde 0, 90, 180 ya da 270 derece.
- (void)rotateTo:(NSInteger)degrees NS_SWIFT_NAME(rotate(to:));

/// Yapıştır (⌘V) tuşunu cihaza gönderir; metin önce cihazın panosuna konur.
- (void)pressPaste;
- (void)pressReturn;

/// Ekrana dokunur. Yer 0…1 arasında, cihazın dik duruşuna göre sol üsttendir. Tür: NSEventTypeLeftMouseDown, Dragged ya da Up.
- (void)touchAt:(CGPoint)point type:(NSEventType)type NS_SWIFT_NAME(touch(at:type:));

@end

NS_ASSUME_NONNULL_END
