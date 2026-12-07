#import <UIKit/UIKit.h>

#import "Settings/SGModPage.h"

#define SGPlayerEffectsEnabledKey @"spotifyglass.taurus.playerEffects.enabled"
#define SGPlayerEffectsEnvironmentKey @"spotifyglass.taurus.playerEffects.environment"
#define SGPlayerEffectsIntensityKey @"spotifyglass.taurus.playerEffects.intensity"
#define SGPlayerEffectsCameraKey @"spotifyglass.taurus.playerEffects.camera"
#define SGPlayerEffectsParticlesKey @"spotifyglass.taurus.playerEffects.particles"
#define SGPlayerEffectsImpactsKey @"spotifyglass.taurus.playerEffects.impacts"
#define SGPlayerEffectsLightingKey @"spotifyglass.taurus.playerEffects.lighting"
#define SGPlayerEffectsQualityKey @"spotifyglass.taurus.playerEffects.quality"

extern NSNotificationName const SGPlayerEffectsDidChangeNotification;

UIViewController *SGPlayerEffectsSettingsPage(void);
NSString *SGPlayerEffectsSummary(void);
void SGRPlayerEffectsUpdate(void);
// Called by the player UI layer; Shared keeps no dependency on Redesigned player classes.
void SGRPlayerEffectsUpdateForField(UIView *field, BOOL visualizerShowing, CGFloat bottomBleed);
