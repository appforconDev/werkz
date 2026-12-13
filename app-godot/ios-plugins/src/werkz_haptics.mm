#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/object/object.h"
#include "core/os/memory.h"

#import <UIKit/UIKit.h>

class WerkzHaptics : public Object {
	GDCLASS(WerkzHaptics, Object);

	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("prepare_impact", "style"), &WerkzHaptics::prepare_impact);
		ClassDB::bind_method(D_METHOD("prepare_selection"), &WerkzHaptics::prepare_selection);
		ClassDB::bind_method(D_METHOD("impact", "style"), &WerkzHaptics::impact);
		ClassDB::bind_method(D_METHOD("selection"), &WerkzHaptics::selection);
		ClassDB::bind_method(D_METHOD("notify", "kind"), &WerkzHaptics::notify);
	}

	UIImpactFeedbackGenerator *_light = nil;
	UIImpactFeedbackGenerator *_medium = nil;
	UIImpactFeedbackGenerator *_heavy = nil;
	UISelectionFeedbackGenerator *_selection = nil;
	UINotificationFeedbackGenerator *_notification_generator = nil;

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
