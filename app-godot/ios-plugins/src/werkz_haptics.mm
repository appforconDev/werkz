#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/object/object.h"
#include "core/os/memory.h"

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Security/Security.h>

@interface WerkzScannerViewController : UIViewController <AVCaptureMetadataOutputObjectsDelegate>
@property(nonatomic, copy) void (^scanHandler)(NSString *value);
@property(nonatomic, copy) void (^cancelHandler)(void);
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@property(nonatomic, assign) BOOL finished;
@end

@implementation WerkzScannerViewController

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = UIColor.blackColor;
	self.captureSession = [[AVCaptureSession alloc] init];
	AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
	NSError *error = nil;
	AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:camera error:&error];
	if (input == nil || ![self.captureSession canAddInput:input]) {
		[self dismissViewControllerAnimated:YES completion:self.cancelHandler];
		return;
	}
	[self.captureSession addInput:input];
	AVCaptureMetadataOutput *output = [[AVCaptureMetadataOutput alloc] init];
	if (![self.captureSession canAddOutput:output]) {
		[self dismissViewControllerAnimated:YES completion:self.cancelHandler];
		return;
	}
	[self.captureSession addOutput:output];
	[output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
	if ([output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode]) {
		output.metadataObjectTypes = @[ AVMetadataObjectTypeQRCode ];
	}
	self.previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:self.captureSession];
	self.previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
	[self.view.layer addSublayer:self.previewLayer];
	UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
	cancel.translatesAutoresizingMaskIntoConstraints = NO;
	[cancel setTitle:@"Avbryt" forState:UIControlStateNormal];
	cancel.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
	cancel.tintColor = UIColor.whiteColor;
	cancel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
	cancel.layer.cornerRadius = 10;
	[cancel addTarget:self action:@selector(cancelScan) forControlEvents:UIControlEventTouchUpInside];
	[self.view addSubview:cancel];
	[NSLayoutConstraint activateConstraints:@[
		[cancel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
		[cancel.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24],
		[cancel.widthAnchor constraintGreaterThanOrEqualToConstant:150],
		[cancel.heightAnchor constraintEqualToConstant:52],
	]];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		[self.captureSession startRunning];
	});
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	self.previewLayer.frame = self.view.bounds;
}

- (void)metadataOutput:(AVCaptureMetadataOutput *)output didOutputMetadataObjects:(NSArray<AVMetadataObject *> *)objects fromConnection:(AVCaptureConnection *)connection {
	if (self.finished) return;
	for (AVMetadataObject *object in objects) {
		if (![object isKindOfClass:AVMetadataMachineReadableCodeObject.class]) continue;
		AVMetadataMachineReadableCodeObject *code = (AVMetadataMachineReadableCodeObject *)object;
		if (![code.type isEqualToString:AVMetadataObjectTypeQRCode] || code.stringValue.length == 0) continue;
		self.finished = YES;
		[self.captureSession stopRunning];
		NSString *value = [code.stringValue copy];
		[self dismissViewControllerAnimated:YES completion:^{
			if (self.scanHandler) self.scanHandler(value);
		}];
		break;
	}
}

- (void)cancelScan {
	if (self.finished) return;
	self.finished = YES;
	[self.captureSession stopRunning];
	[self dismissViewControllerAnimated:YES completion:self.cancelHandler];
}

- (void)viewDidDisappear:(BOOL)animated {
	[super viewDidDisappear:animated];
	if (self.captureSession.isRunning) [self.captureSession stopRunning];
}
@end

static UIViewController *werkz_top_view_controller(void) {
	UIWindow *key_window = nil;
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
		for (UIWindow *window in ((UIWindowScene *)scene).windows) {
			if (window.isKeyWindow) { key_window = window; break; }
			if (key_window == nil && !window.hidden) key_window = window;
		}
		if (key_window != nil) break;
	}
	if (key_window == nil) return nil;
	UIViewController *top = key_window.rootViewController;
	while (top != nil && top.presentedViewController != nil) top = top.presentedViewController;
	return top;
}

class WerkzHaptics : public Object {
	GDCLASS(WerkzHaptics, Object);

	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("prepare_impact", "style"), &WerkzHaptics::prepare_impact);
		ClassDB::bind_method(D_METHOD("prepare_selection"), &WerkzHaptics::prepare_selection);
		ClassDB::bind_method(D_METHOD("impact", "style"), &WerkzHaptics::impact);
		ClassDB::bind_method(D_METHOD("selection"), &WerkzHaptics::selection);
		ClassDB::bind_method(D_METHOD("notify", "kind"), &WerkzHaptics::notify);
		ClassDB::bind_method(D_METHOD("scan_qr"), &WerkzHaptics::scan_qr);
		ClassDB::bind_method(D_METHOD("keychain_save", "host", "port", "session_token", "last_event_id"), &WerkzHaptics::keychain_save);
		ClassDB::bind_method(D_METHOD("keychain_load"), &WerkzHaptics::keychain_load);
		ClassDB::bind_method(D_METHOD("keychain_delete"), &WerkzHaptics::keychain_delete);
		ADD_SIGNAL(MethodInfo("qr_scanned", PropertyInfo(Variant::STRING, "raw_value")));
		ADD_SIGNAL(MethodInfo("scan_cancelled"));
		ADD_SIGNAL(MethodInfo("camera_denied"));
	}

	UIImpactFeedbackGenerator *_light = nil;
	UIImpactFeedbackGenerator *_medium = nil;
	UIImpactFeedbackGenerator *_heavy = nil;
	UISelectionFeedbackGenerator *_selection = nil;
	UINotificationFeedbackGenerator *_notification_generator = nil;
	WerkzScannerViewController *_scanner = nil;
	NSString *_keychain_service = @"com.winberghmedia.werkzcameraspike.pairing";
	NSString *_keychain_account = @"pairing-session";

	NSMutableDictionary *keychain_query() {
		return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
			(__bridge id)kSecAttrService: _keychain_service,
			(__bridge id)kSecAttrAccount: _keychain_account} mutableCopy];
	}

	void emit_camera_denied() {
		call_deferred("emit_signal", String("camera_denied"));
		UIViewController *presenter = werkz_top_view_controller();
		if (presenter == nil) return;
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Kamerabehörighet behövs"
			message:@"Tillåt kameraåtkomst i Inställningar för att skanna datorns Werkz QR-kod."
			preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"Avbryt" style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Öppna Inställningar" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
			[UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
		}]];
		[presenter presentViewController:alert animated:YES completion:nil];
	}

	void present_scanner() {
		UIViewController *presenter = werkz_top_view_controller();
		if (presenter == nil || _scanner != nil) return;
		_scanner = [[WerkzScannerViewController alloc] init];
		_scanner.modalPresentationStyle = UIModalPresentationFullScreen;
		_scanner.scanHandler = ^(NSString *value) {
			this->notify(String("success"));
			this->_scanner = nil;
			this->call_deferred("emit_signal", String("qr_scanned"), String([value UTF8String]));
		};
		_scanner.cancelHandler = ^{
			this->_scanner = nil;
			this->call_deferred("emit_signal", String("scan_cancelled"));
		};
		[presenter presentViewController:_scanner animated:YES completion:nil];
	}

	UIImpactFeedbackGenerator *impact_generator(const String &p_style) {
		if (p_style == "light") {
			return _light;
		}
		if (p_style == "medium") {
			return _medium;
		}
		if (p_style == "heavy") {
			return _heavy;
		}
		ERR_FAIL_V_MSG(nullptr, "[WerkzHaptics] Unknown impact style. Expected light, medium, or heavy.");
	}

public:
	WerkzHaptics() {
		_light = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
		_medium = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
		_heavy = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
		_selection = [[UISelectionFeedbackGenerator alloc] init];
		_notification_generator = [[UINotificationFeedbackGenerator alloc] init];
	}

	~WerkzHaptics() {
		_light = nil;
		_medium = nil;
		_heavy = nil;
		_selection = nil;
		_notification_generator = nil;
	}

	void prepare_impact(const String &p_style) {
		UIImpactFeedbackGenerator *generator = impact_generator(p_style);
		if (generator != nil) {
			[generator prepare];
		}
	}

	void prepare_selection() {
		[_selection prepare];
	}

	void impact(const String &p_style) {
		UIImpactFeedbackGenerator *generator = impact_generator(p_style);
		if (generator != nil) {
			[generator impactOccurred];
		}
	}

	void selection() {
		[_selection selectionChanged];
	}

	void notify(const String &p_kind) {
		if (p_kind == "success") {
			[_notification_generator notificationOccurred:UINotificationFeedbackTypeSuccess];
		} else if (p_kind == "warning") {
			[_notification_generator notificationOccurred:UINotificationFeedbackTypeWarning];
		} else if (p_kind == "error") {
			[_notification_generator notificationOccurred:UINotificationFeedbackTypeError];
		} else {
			ERR_FAIL_MSG("[WerkzHaptics] Unknown notification kind. Expected success, warning, or error.");
		}
	}

	void scan_qr() {
		AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
		if (status == AVAuthorizationStatusAuthorized) {
			present_scanner();
			return;
		}
		if (status == AVAuthorizationStatusNotDetermined) {
			[AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
				dispatch_async(dispatch_get_main_queue(), ^{
					if (granted) present_scanner(); else emit_camera_denied();
				});
			}];
			return;
		}
		emit_camera_denied();
	}

	bool keychain_save(const String &p_host, int64_t p_port, const String &p_session_token, const String &p_last_event_id) {
		CharString host_utf8 = p_host.utf8();
		CharString token_utf8 = p_session_token.utf8();
		CharString event_utf8 = p_last_event_id.utf8();
		NSDictionary *values = @{@"host": [NSString stringWithUTF8String:host_utf8.get_data()],
			@"port": @(p_port),
			@"sessionToken": [NSString stringWithUTF8String:token_utf8.get_data()],
			@"lastEventId": [NSString stringWithUTF8String:event_utf8.get_data()]};
		NSError *error = nil;
		NSData *data = [NSJSONSerialization dataWithJSONObject:values options:0 error:&error];
		if (data == nil) return false;
		NSMutableDictionary *query = keychain_query();
		SecItemDelete((__bridge CFDictionaryRef)query);
		query[(__bridge id)kSecValueData] = data;
		query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
		OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, nil);
		if (status != errSecSuccess) ERR_PRINT(vformat("Keychain save failed: %d", (int)status));
		return status == errSecSuccess;
	}

	Dictionary keychain_load() {
		NSMutableDictionary *query = keychain_query();
		query[(__bridge id)kSecReturnData] = @YES;
		query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
		CFTypeRef result = nil;
		OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
		Dictionary output;
		if (status != errSecSuccess || result == nil) return output;
		NSData *data = CFBridgingRelease(result);
		id decoded = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
		if (![decoded isKindOfClass:NSDictionary.class]) return output;
		NSDictionary *values = (NSDictionary *)decoded;
		output[String("host")] = String([values[@"host"] UTF8String]);
		output[String("port")] = (int)[values[@"port"] intValue];
		output[String("sessionToken")] = String([values[@"sessionToken"] UTF8String]);
		output[String("lastEventId")] = String([values[@"lastEventId"] UTF8String]);
		return output;
	}

	bool keychain_delete() {
		OSStatus status = SecItemDelete((__bridge CFDictionaryRef)keychain_query());
		return status == errSecSuccess || status == errSecItemNotFound;
	}
};

static WerkzHaptics *werkz_haptics = nullptr;

void register_werkz_haptics_types() {
	werkz_haptics = memnew(WerkzHaptics);
	Engine::get_singleton()->add_singleton(Engine::Singleton("WerkzHaptics", werkz_haptics));
}

void unregister_werkz_haptics_types() {
	if (werkz_haptics != nullptr) {
		memdelete(werkz_haptics);
		werkz_haptics = nullptr;
	}
}
