#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/object/object.h"
#include "core/os/memory.h"

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Vision/Vision.h>
#import <CoreImage/CoreImage.h>
#import <Security/Security.h>

@interface WerkzScannerViewController : UIViewController <AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate>
@property(nonatomic, copy) void (^scanHandler)(NSString *value);
@property(nonatomic, copy) void (^cancelHandler)(void);
@property(nonatomic, copy) void (^manualEntryHandler)(void);
@property(nonatomic, copy) void (^errorHandler)(NSString *message);
@property(nonatomic, strong) AVCaptureSession *captureSession;
@property(nonatomic, strong) AVCaptureVideoDataOutput *videoOutput;
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@property(nonatomic, strong) UIView *cameraFrame;
@property(nonatomic, strong) UIView *header;
@property(nonatomic, strong) UIButton *backButton;
@property(nonatomic, strong) UIButton *manualEntryButton;
@property(nonatomic, strong) dispatch_queue_t analysisQueue;
@property(nonatomic, assign) BOOL finished;
@property(nonatomic, assign) BOOL analysisInFlight;
@property(nonatomic, assign) CFTimeInterval lastAnalysisTime;
@property(nonatomic, assign) NSUInteger metadataCallbackCount;
@end

@implementation WerkzScannerViewController

- (void)viewDidLoad {
	[super viewDidLoad];
	self.view.backgroundColor = [UIColor colorWithRed:242.0 / 255.0 green:232.0 / 255.0 blue:208.0 / 255.0 alpha:1.0];
	self.analysisQueue = dispatch_queue_create("com.winberghmedia.werkz.qr-analysis", DISPATCH_QUEUE_SERIAL);
	self.captureSession = [[AVCaptureSession alloc] init];
	AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
	NSError *error = nil;
	AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:camera error:&error];
	if (input == nil || ![self.captureSession canAddInput:input]) {
		[self failWithMessage:error.localizedDescription ?: @"Kunde inte starta iPhone-kameran."];
		return;
	}
	[self.captureSession addInput:input];
	self.captureSession.sessionPreset = AVCaptureSessionPreset1280x720;

	AVCaptureMetadataOutput *output = [[AVCaptureMetadataOutput alloc] init];
	if (![self.captureSession canAddOutput:output]) {
		[self failWithMessage:@"iOS kunde inte starta QR-metadatautgången."];
		return;
	}
	[self.captureSession addOutput:output];
	[output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
	BOOL qrAvailable = [output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode];
#ifdef DEBUG_ENABLED
	NSLog(@"[Werkz QR] metadata output added=%d qrAvailable=%d available=%@ rectOfInterest(before)=%@", [self.captureSession.outputs containsObject:output], qrAvailable, output.availableMetadataObjectTypes, NSStringFromCGRect(output.rectOfInterest));
#endif
	if (!qrAvailable) {
		[self failWithMessage:@"Den här iOS-kameran erbjuder inte QR-avkodning."];
		return;
	}
	// Metadata types must be assigned after addOutput:. Search the complete frame.
	output.metadataObjectTypes = @[ AVMetadataObjectTypeQRCode ];
	output.rectOfInterest = CGRectMake(0.0, 0.0, 1.0, 1.0);
#ifdef DEBUG_ENABLED
	NSLog(@"[Werkz QR] metadata types=%@ rectOfInterest=%@", output.metadataObjectTypes, NSStringFromCGRect(output.rectOfInterest));
#endif

	// Vision is the primary decoder. Unlike AVCaptureMetadataOutput, this is the
	// same native engine mobile_scanner 7.3.0 uses on iOS. Try the original and
	// color-inverted image for daemon terminals that render light modules on dark.
	self.videoOutput = [[AVCaptureVideoDataOutput alloc] init];
	self.videoOutput.alwaysDiscardsLateVideoFrames = YES;
	self.videoOutput.videoSettings = @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) };
	if (![self.captureSession canAddOutput:self.videoOutput]) {
		[self failWithMessage:@"iOS kunde inte starta kameraanalysen för QR."];
		return;
	}
	[self.captureSession addOutput:self.videoOutput];
	[self.videoOutput setSampleBufferDelegate:self queue:self.analysisQueue];
	AVCaptureConnection *videoConnection = [self.videoOutput connectionWithMediaType:AVMediaTypeVideo];
	if (videoConnection.isVideoOrientationSupported) videoConnection.videoOrientation = AVCaptureVideoOrientationPortrait;

	self.header = [[UIView alloc] initWithFrame:CGRectZero];
	self.header.backgroundColor = [UIColor colorWithRed:46.0 / 255.0 green:49.0 / 255.0 blue:52.0 / 255.0 alpha:1.0];
	self.header.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:self.header];
	UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
	title.attributedText = [[NSAttributedString alloc] initWithString:@"SCAN PAIRING QR" attributes:@{ NSKernAttributeName: @2.0 }];
	title.textColor = [UIColor colorWithRed:242.0 / 255.0 green:232.0 / 255.0 blue:208.0 / 255.0 alpha:1.0];
	title.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
	title.adjustsFontSizeToFitWidth = YES;
	title.minimumScaleFactor = 0.8;
	title.textAlignment = NSTextAlignmentCenter;
	title.translatesAutoresizingMaskIntoConstraints = NO;
	[self.header addSubview:title];
	self.backButton = [UIButton buttonWithType:UIButtonTypeSystem];
	self.backButton.translatesAutoresizingMaskIntoConstraints = NO;
	[self.backButton setTitle:@"‹" forState:UIControlStateNormal];
	self.backButton.titleLabel.font = [UIFont systemFontOfSize:32 weight:UIFontWeightRegular];
	self.backButton.tintColor = title.textColor;
	[self.backButton addTarget:self action:@selector(cancelScan) forControlEvents:UIControlEventTouchUpInside];
	[self.header addSubview:self.backButton];

	self.cameraFrame = [[UIView alloc] initWithFrame:CGRectZero];
	self.cameraFrame.translatesAutoresizingMaskIntoConstraints = NO;
	self.cameraFrame.backgroundColor = UIColor.blackColor;
	self.cameraFrame.layer.borderColor = [UIColor colorWithRed:76.0 / 255.0 green:81.0 / 255.0 blue:86.0 / 255.0 alpha:1.0].CGColor;
	self.cameraFrame.layer.borderWidth = 3.0;
	[self.view addSubview:self.cameraFrame];
	self.previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:self.captureSession];
	self.previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
	[self.cameraFrame.layer insertSublayer:self.previewLayer atIndex:0];
	self.manualEntryButton = [UIButton buttonWithType:UIButtonTypeSystem];
	self.manualEntryButton.translatesAutoresizingMaskIntoConstraints = NO;
	[self.manualEntryButton setTitle:@"ENTER BY HAND" forState:UIControlStateNormal];
	self.manualEntryButton.titleLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
	self.manualEntryButton.tintColor = [UIColor colorWithRed:76.0 / 255.0 green:81.0 / 255.0 blue:86.0 / 255.0 alpha:1.0];
	[self.manualEntryButton addTarget:self action:@selector(openManualEntry) forControlEvents:UIControlEventTouchUpInside];
	[self.view addSubview:self.manualEntryButton];
	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[self.header.topAnchor constraintEqualToAnchor:self.view.topAnchor],
		[self.header.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[self.header.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[self.header.bottomAnchor constraintEqualToAnchor:safe.topAnchor constant:56.0],
		[self.backButton.leadingAnchor constraintEqualToAnchor:self.header.leadingAnchor constant:12.0],
		[self.backButton.centerYAnchor constraintEqualToAnchor:safe.topAnchor constant:28.0],
		[self.backButton.widthAnchor constraintEqualToConstant:40.0],
		[self.backButton.heightAnchor constraintEqualToConstant:48.0],
		[title.centerXAnchor constraintEqualToAnchor:self.header.centerXAnchor],
		[title.centerYAnchor constraintEqualToAnchor:safe.topAnchor constant:28.0],
		[title.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.backButton.trailingAnchor constant:8.0],
		[title.trailingAnchor constraintLessThanOrEqualToAnchor:self.header.trailingAnchor constant:-12.0],
		[self.manualEntryButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
		[self.manualEntryButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0],
		[self.manualEntryButton.heightAnchor constraintEqualToConstant:44.0],
		[self.cameraFrame.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
		[self.cameraFrame.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
		[self.cameraFrame.topAnchor constraintEqualToAnchor:self.header.bottomAnchor constant:16.0],
		[self.cameraFrame.bottomAnchor constraintEqualToAnchor:self.manualEntryButton.topAnchor constant:-16.0],
	]];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		[self.captureSession startRunning];
	});
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	self.previewLayer.frame = self.cameraFrame.bounds;
}

- (void)metadataOutput:(AVCaptureMetadataOutput *)output didOutputMetadataObjects:(NSArray<AVMetadataObject *> *)objects fromConnection:(AVCaptureConnection *)connection {
	self.metadataCallbackCount++;
#ifdef DEBUG_ENABLED
	NSMutableArray *descriptions = [NSMutableArray arrayWithCapacity:objects.count];
	for (AVMetadataObject *object in objects) {
		[descriptions addObject:[NSString stringWithFormat:@"%@:%@", object.type, [object isKindOfClass:AVMetadataMachineReadableCodeObject.class] ? ((AVMetadataMachineReadableCodeObject *)object).stringValue ?: @"<nil>" : @"<other>"]];
	}
	NSLog(@"[Werkz QR] metadata callback #%lu objects=%@", (unsigned long)self.metadataCallbackCount, descriptions);
#endif
	if (self.finished) return;
	for (AVMetadataObject *object in objects) {
		if (![object isKindOfClass:AVMetadataMachineReadableCodeObject.class]) continue;
		AVMetadataMachineReadableCodeObject *code = (AVMetadataMachineReadableCodeObject *)object;
		if (![code.type isEqualToString:AVMetadataObjectTypeQRCode] || code.stringValue.length == 0) continue;
		[self completeWithValue:code.stringValue source:@"AVCaptureMetadataOutput"];
		break;
	}
}

- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
	if (self.finished || self.analysisInFlight) return;
	CFTimeInterval now = CACurrentMediaTime();
	if (now - self.lastAnalysisTime < 0.25) return; // At most four normal+inverted attempts per second.
	CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
	if (pixelBuffer == nil) return;
	self.lastAnalysisTime = now;
	self.analysisInFlight = YES;
	CIImage *image = [CIImage imageWithCVPixelBuffer:pixelBuffer];
	[self detectQRInImage:image completion:^(NSString *value, NSError *error) {
		if (value.length > 0) {
			[self completeWithValue:value source:@"Vision"];
		} else if (error != nil) {
#ifdef DEBUG_ENABLED
			NSLog(@"[Werkz QR] Vision error: %@", error);
#endif
		}
		self.analysisInFlight = NO;
	}];
}

- (void)detectQRInImage:(CIImage *)image completion:(void (^)(NSString *value, NSError *error))completion {
	VNDetectBarcodesRequest *normalRequest = [[VNDetectBarcodesRequest alloc] init];
	normalRequest.symbologies = @[ VNBarcodeSymbologyQR ];
	VNImageRequestHandler *normalHandler = [[VNImageRequestHandler alloc] initWithCIImage:image orientation:kCGImagePropertyOrientationUp options:@{}];
	NSError *normalError = nil;
	if ([normalHandler performRequests:@[ normalRequest ] error:&normalError]) {
		for (VNBarcodeObservation *observation in normalRequest.results) {
			if (observation.symbology == VNBarcodeSymbologyQR && observation.payloadStringValue.length > 0) {
				completion(observation.payloadStringValue, nil);
				return;
			}
		}
	}
	CIImage *inverted = [image imageByApplyingFilter:@"CIColorInvert"];
	VNDetectBarcodesRequest *invertedRequest = [[VNDetectBarcodesRequest alloc] init];
	invertedRequest.symbologies = @[ VNBarcodeSymbologyQR ];
	VNImageRequestHandler *invertedHandler = [[VNImageRequestHandler alloc] initWithCIImage:inverted orientation:kCGImagePropertyOrientationUp options:@{}];
	NSError *invertedError = nil;
	if ([invertedHandler performRequests:@[ invertedRequest ] error:&invertedError]) {
		for (VNBarcodeObservation *observation in invertedRequest.results) {
			if (observation.symbology == VNBarcodeSymbologyQR && observation.payloadStringValue.length > 0) {
#ifdef DEBUG_ENABLED
				NSLog(@"[Werkz QR] decoded color-inverted frame");
#endif
				completion(observation.payloadStringValue, nil);
				return;
			}
		}
	}
	completion(nil, invertedError ?: normalError);
}

- (void)completeWithValue:(NSString *)value source:(NSString *)source {
	if (![NSThread isMainThread]) {
		NSString *valueCopy = [value copy];
		NSString *sourceCopy = [source copy];
		dispatch_async(dispatch_get_main_queue(), ^{ [self completeWithValue:valueCopy source:sourceCopy]; });
		return;
	}
	if (self.finished || value.length == 0) return;
	self.finished = YES;
#ifdef DEBUG_ENABLED
	NSLog(@"[Werkz QR] decoded via %@", source);
#endif
	[self.captureSession stopRunning];
	NSString *copy = [value copy];
	[self dismissViewControllerAnimated:YES completion:^{
		if (self.scanHandler) self.scanHandler(copy);
	}];
}

- (void)failWithMessage:(NSString *)message {
	if (![NSThread isMainThread]) {
		NSString *messageCopy = [message copy];
		dispatch_async(dispatch_get_main_queue(), ^{ [self failWithMessage:messageCopy]; });
		return;
	}
	if (self.finished) return;
	self.finished = YES;
	[self.captureSession stopRunning];
	[self dismissViewControllerAnimated:YES completion:^{
		if (self.errorHandler) self.errorHandler(message);
	}];
}

- (void)openManualEntry {
	if (self.finished) return;
	self.finished = YES;
	[self.captureSession stopRunning];
	[self dismissViewControllerAnimated:YES completion:^{
		if (self.manualEntryHandler) self.manualEntryHandler();
	}];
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
		ADD_SIGNAL(MethodInfo("scanner_error", PropertyInfo(Variant::STRING, "message")));
		ADD_SIGNAL(MethodInfo("manual_entry_requested"));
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
		_scanner.manualEntryHandler = ^{
			this->_scanner = nil;
			this->call_deferred("emit_signal", String("manual_entry_requested"));
		};
		_scanner.errorHandler = ^(NSString *message) {
			this->_scanner = nil;
			this->call_deferred("emit_signal", String("scanner_error"), String([message UTF8String]));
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
