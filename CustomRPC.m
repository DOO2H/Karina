#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma mark - Storage Keys & Notifications

static NSString *const kRPCEnabled            = @"crpc_v2_enabled";
static NSString *const kRPCToken              = @"crpc_v2_token"; // Legacy key — purged on launch, never written
static NSString *const kRPCName               = @"crpc_v2_name";
static NSString *const kRPCDetails            = @"crpc_v2_details";
static NSString *const kRPCDetailsURL         = @"crpc_v2_details_url";
static NSString *const kRPCState              = @"crpc_v2_state";
static NSString *const kRPCStateURL           = @"crpc_v2_state_url";
static NSString *const kRPCLine3              = @"crpc_v2_line3";
static NSString *const kRPCLine3Mode          = @"crpc_v2_line3_mode"; // 0 = Separate 3rd Line, 1 = Merge w/ Line 2
static NSString *const kRPCType               = @"crpc_v2_type";
static NSString *const kRPCDisplayType        = @"crpc_v2_display_type";
static NSString *const kRPCOnlineStatus       = @"crpc_v2_online_status";
static NSString *const kRPCPlatform           = @"crpc_v2_platform";
static NSString *const kRPCStreamURL          = @"crpc_v2_stream_url";
static NSString *const kRPCAppID              = @"crpc_v2_app_id";
static NSString *const kRPCLargeImage         = @"crpc_v2_large_image";
static NSString *const kRPCLargeText          = @"crpc_v2_large_text";
static NSString *const kRPCLargeURL           = @"crpc_v2_large_url";
static NSString *const kRPCSmallImage         = @"crpc_v2_small_image";
static NSString *const kRPCSmallText          = @"crpc_v2_small_text";
static NSString *const kRPCSmallURL           = @"crpc_v2_small_url";
static NSString *const kRPCAllowExternalProxy = @"crpc_v2_allow_external_proxy"; // Defaults to NO
static NSString *const kRPCPartyEnabled       = @"crpc_v2_party_enabled";
static NSString *const kRPCPartyLabel         = @"crpc_v2_party_label";
static NSString *const kRPCPartyMode          = @"crpc_v2_party_mode"; // 0 = Own Line (Separate), 1 = Beside Line 2
static NSString *const kRPCPartyCurrent       = @"crpc_v2_party_current";
static NSString *const kRPCPartyMax           = @"crpc_v2_party_max";
static NSString *const kRPCBtn1Label          = @"crpc_v2_btn1_label";
static NSString *const kRPCBtn1URL            = @"crpc_v2_btn1_url";
static NSString *const kRPCBtn2Label          = @"crpc_v2_btn2_label";
static NSString *const kRPCBtn2URL            = @"crpc_v2_btn2_url";
static NSString *const kRPCStartTime          = @"crpc_v2_start_time";
static NSString *const kRPCDurationMins       = @"crpc_v2_duration_mins";
static NSString *const kRPCPresets            = @"crpc_v2_presets";
static NSString *const kRPCRotateEnabled      = @"crpc_v2_rotate_enabled";
static NSString *const kRPCRotateInterval     = @"crpc_v2_rotate_interval";
static NSString *const kRPCTriggerMode        = @"crpc_v2_trigger_mode";
static NSString *const kRPCAssetCache         = @"crpc_v2_asset_cache";

static NSString *const kRPCStatusNotification    = @"CustomRPCV2StatusDidChange";
static NSString *const kRPCPresencesNotification = @"CustomRPCV2PresencesDidChange";

// Apple defaults NSURLSessionWebSocketTask.maximumMessageSize to 1 MB (1,048,576 bytes).
// Discord's uncompressed READY payload routinely exceeds 2–20+ MB for multi-server accounts.
static const NSInteger kCRPCMaxWebSocketMessageBytes = 64 * 1024 * 1024; // 64 MB

#pragma mark - Safe Helpers

static NSString *crpc_str(id val, NSString *fallback) {
    return [val isKindOfClass:[NSString class]] ? (NSString *)val : fallback;
}

static NSInteger crpc_int(id val, NSInteger fallback) {
    return [val respondsToSelector:@selector(integerValue)] ? [val integerValue] : fallback;
}

static double crpc_double(id val, double fallback) {
    return [val respondsToSelector:@selector(doubleValue)] ? [val doubleValue] : fallback;
}

static BOOL crpc_bool(id val, BOOL fallback) {
    return [val respondsToSelector:@selector(boolValue)] ? [val boolValue] : fallback;
}

static NSString *crpc_trim(NSString *val) {
    if (![val isKindOfClass:[NSString class]]) return @"";
    return [val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *crpc_clamp(NSString *val, NSUInteger maxLen) {
    if (![val isKindOfClass:[NSString class]] || val.length == 0) return @"";
    if (val.length <= maxLen) return val;
    NSRange lastSeq = [val rangeOfComposedCharacterSequenceAtIndex:maxLen - 1];
    NSUInteger end = NSMaxRange(lastSeq);
    if (end > maxLen) {
        end = lastSeq.location;
    }
    return (end > 0) ? [val substringToIndex:end] : @"";
}

static BOOL crpc_isDigitsOnly(NSString *val, NSUInteger minLen, NSUInteger maxLen) {
    if (![val isKindOfClass:[NSString class]]) return NO;
    if (val.length < minLen || val.length > maxLen) return NO;
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    return ([val rangeOfCharacterFromSet:nonDigits].location == NSNotFound);
}

static NSString *crpc_validURL(NSString *raw) {
    NSString *trimmed = crpc_trim(raw);
    if (trimmed.length < 8 || trimmed.length > 256) return nil;
    if (![trimmed hasPrefix:@"http://"] && ![trimmed hasPrefix:@"https://"]) return nil;
    NSURL *u = [NSURL URLWithString:trimmed];
    return (u && u.host.length > 0) ? trimmed : nil;
}

static BOOL crpc_isDiscordAPIRequest(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    if (host.length == 0) return NO;
    BOOL validHost = [host isEqualToString:@"discord.com"] ||
                     [host isEqualToString:@"discordapp.com"] ||
                     [host isEqualToString:@"canary.discord.com"] ||
                     [host isEqualToString:@"ptb.discord.com"];
    return validHost && [url.path hasPrefix:@"/api/"];
}

static NSURL *crpc_gatewayURLFromBase(NSString *base) {
    NSString *candidate = crpc_trim(base);
    if (candidate.length == 0) candidate = @"wss://gateway.discord.gg";
    NSURLComponents *comps = [NSURLComponents componentsWithString:candidate];
    if (!comps || ![comps.scheme.lowercaseString isEqualToString:@"wss"] || comps.host.length == 0) {
        comps = [NSURLComponents componentsWithString:@"wss://gateway.discord.gg"];
    }
    if (comps.path.length == 0) {
        comps.path = @"/";
    }
    NSMutableArray<NSURLQueryItem *> *items = comps.queryItems ? [comps.queryItems mutableCopy] : [NSMutableArray array];
    BOOL hasV = NO;
    BOOL hasEncoding = NO;
    for (NSURLQueryItem *item in items) {
        if ([item.name isEqualToString:@"v"]) hasV = YES;
        if ([item.name isEqualToString:@"encoding"]) hasEncoding = YES;
    }
    if (!hasV) [items addObject:[NSURLQueryItem queryItemWithName:@"v" value:@"10"]];
    if (!hasEncoding) [items addObject:[NSURLQueryItem queryItemWithName:@"encoding" value:@"json"]];
    comps.queryItems = items;
    return comps.URL ?: [NSURL URLWithString:@"wss://gateway.discord.gg/?v=10&encoding=json"];
}

#pragma mark - Gateway & Presence Manager

@interface CustomRPCManager : NSObject

@property (nonatomic, strong) NSURLSession *session;
@property (atomic, strong)    NSURLSessionWebSocketTask *wsTask;
@property (nonatomic, strong) NSTimer *heartbeatTimer;
@property (nonatomic, strong) NSTimer *handshakeTimer;
@property (nonatomic, strong) NSTimer *readyPresenceTimer;
@property (nonatomic, strong) NSTimer *rotationTimer;
@property (nonatomic, strong) NSTimer *variableTimer;
@property (nonatomic, strong) NSTimer *debounceTimer;

@property (atomic, copy)      NSString *sessionToken; // In-memory only
@property (nonatomic, assign) BOOL fatalCloseHit;
@property (nonatomic, assign) NSInteger retryCount;
@property (nonatomic, assign) NSInteger reconnectGen;
@property (nonatomic, assign) NSInteger lookupGen;
@property (nonatomic, copy)   NSString *lastCloseSummary;
@property (nonatomic, copy)   NSString *pendingLookupQuery;

@property (nonatomic, strong) NSNumber *lastSeq;
@property (nonatomic, copy)   NSString *sessionID;
@property (nonatomic, copy)   NSString *resumeGatewayURL;
@property (nonatomic, assign) BOOL isConnected;
@property (nonatomic, assign) BOOL isConnecting;
@property (nonatomic, assign) BOOL passiveListenerActive;
@property (nonatomic, assign) BOOL awaitingHeartbeatAck;
@property (nonatomic, assign) BOOL presenceNotifyScheduled;
@property (nonatomic, assign) NSInteger rotationIndex;
@property (nonatomic, assign) NSTimeInterval lastHeartbeatSentAt;
@property (nonatomic, assign) NSInteger lastPingMs;
@property (nonatomic, assign) NSTimeInterval lastPresenceSentAt;

@property (nonatomic, copy)   NSString *statusText;
@property (nonatomic, strong) NSMutableArray<NSString *> *logs;

// Live tracked Discord users & presences for "Copy Someone's Activity"
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *trackedUsers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *trackedPresences;
@property (nonatomic, strong) NSMutableArray<NSString *> *knownGuildIDs;

+ (instancetype)shared;
- (void)logMessage:(NSString *)msg;
- (void)captureToken:(NSString *)token;
- (BOOL)hasValidToken;
- (void)resetRetryStateForUserAction;
- (void)verifyConnectionOnForeground;
- (long long)currentStartTimestampMs;
- (void)connectIfEnabled;
- (void)startPassiveListenerForCopy;
- (void)stopPassiveListenerIfRPCDisabled;
- (void)disconnectForceFreshSession:(BOOL)clearSession;
- (void)disconnectForceFreshSession:(BOOL)clearSession status:(NSString *)statusText;
- (void)schedulePresenceUpdate;
- (void)resetTimerNow;
- (NSString *)resolveDynamicVariables:(NSString *)input;
- (NSDictionary *)currentConfigDictionary;
- (void)applyConfigDictionary:(NSDictionary *)dict preserveTimer:(BOOL)preserveTimer;
- (void)restartAutomationTimers;

// Activity copier helpers
- (NSArray<NSDictionary *> *)allDetectedActivityEntries;
- (NSDictionary *)configDictionaryFromDiscordActivity:(NSDictionary *)activity onlineStatus:(NSString *)onlineStatus;
- (void)requestPresenceLookupForQuery:(NSString *)query;

@end

@implementation CustomRPCManager

+ (instancetype)shared {
    static CustomRPCManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CustomRPCManager alloc] init];
        instance.statusText = @"Idle (manual connect)";
        instance.logs = [NSMutableArray array];
        instance.lastPingMs = -1;
        instance.trackedUsers = [NSMutableDictionary dictionary];
        instance.trackedPresences = [NSMutableDictionary dictionary];
        instance.knownGuildIDs = [NSMutableArray array];

        // Purge any legacy persisted token so dead tokens never survive restarts
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        if ([ud objectForKey:kRPCToken] != nil) {
            [ud removeObjectForKey:kRPCToken];
            [ud synchronize];
        }
    });
    return instance;
}

- (void)logMessage:(NSString *)msg {
    if (!msg) return;
    void (^block)(void) = ^{
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm:ss";
        NSString *line = [NSString stringWithFormat:@"[%@] %@", [df stringFromDate:[NSDate date]], msg];
        [self.logs insertObject:line atIndex:0];
        if (self.logs.count > 40) {
            [self.logs removeLastObject];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:kRPCStatusNotification object:nil];
    };
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

- (void)updateStatus:(NSString *)text {
    if (!text) return;
    void (^block)(void) = ^{
        self.statusText = text;
        [[NSNotificationCenter defaultCenter] postNotificationName:kRPCStatusNotification object:nil];
    };
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

- (BOOL)hasValidToken {
    NSString *tok = self.sessionToken;
    return (tok != nil && tok.length >= 30);
}

- (void)resetRetryStateForUserAction {
    void (^block)(void) = ^{
        self.reconnectGen += 1;
        self.retryCount = 0;
        self.lastCloseSummary = nil;
        if ([self hasValidToken]) {
            self.fatalCloseHit = NO;
        }
    };
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

- (void)verifyConnectionOnForeground {
    void (^block)(void) = ^{
        if ((self.isConnected || self.isConnecting) &&
            (!self.wsTask || self.wsTask.state != NSURLSessionTaskStateRunning)) {
            [self disconnectForceFreshSession:NO status:@"Paused in background — tap Apply"];
            [self logMessage:@"Socket closed while in background."];
        }
    };
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

- (void)captureToken:(NSString *)token {
    if (![token isKindOfClass:[NSString class]]) return;
    NSString *trimmed = crpc_trim(token);
    if (trimmed.length < 30) return;
    if ([trimmed hasPrefix:@"Bearer "] || [trimmed hasPrefix:@"Bot "] || [trimmed hasPrefix:@"Basic "]) return;
    // Reject strings containing internal whitespace (malformed headers/paste)
    if ([trimmed rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self.sessionToken isEqualToString:trimmed]) {
            self.sessionToken = trimmed;
            self.fatalCloseHit = NO;
            self.retryCount = 0;
            self.lastCloseSummary = nil;
            // Clear stale session ID when token changes so we never Op 6 resume across tokens
            self.sessionID = nil;
            self.resumeGatewayURL = nil;
            self.lastSeq = nil;
            // Never auto-connect here — wait for explicit Apply / Start Live Scan
            [self logMessage:@"Captured in-memory Discord API token."];
        }
    });
}

#pragma mark - Dynamic Variables

- (NSString *)resolveDynamicVariables:(NSString *)input {
    if (![input isKindOfClass:[NSString class]] || input.length == 0) return @"";
    NSMutableString *str = [input mutableCopy];

    if ([str containsString:@"{battery}"]) {
        UIDevice *dev = [UIDevice currentDevice];
        dev.batteryMonitoringEnabled = YES;
        float lvl = dev.batteryLevel;
        NSString *batStr = (lvl >= 0.0f) ? [NSString stringWithFormat:@"%d%%", (int)roundf(lvl * 100.0f)] : @"100%";
        [str replaceOccurrencesOfString:@"{battery}" withString:batStr options:0 range:NSMakeRange(0, str.length)];
    }
    if ([str containsString:@"{time}"]) {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm";
        [str replaceOccurrencesOfString:@"{time}" withString:[df stringFromDate:[NSDate date]] options:0 range:NSMakeRange(0, str.length)];
    }
    if ([str containsString:@"{date}"]) {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"MMM d";
        [str replaceOccurrencesOfString:@"{date}" withString:[df stringFromDate:[NSDate date]] options:0 range:NSMakeRange(0, str.length)];
    }
    if ([str containsString:@"{device}"]) {
        NSString *model = [UIDevice currentDevice].model ?: @"iPhone";
        [str replaceOccurrencesOfString:@"{device}" withString:model options:0 range:NSMakeRange(0, str.length)];
    }
    if ([str containsString:@"{ios}"]) {
        NSString *ver = [UIDevice currentDevice].systemVersion ?: @"16.6";
        [str replaceOccurrencesOfString:@"{ios}" withString:ver options:0 range:NSMakeRange(0, str.length)];
    }
    return [str copy];
}

- (BOOL)usesDynamicVariables {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray *keys = @[kRPCName, kRPCDetails, kRPCState, kRPCLine3, kRPCPartyLabel, kRPCLargeText, kRPCSmallText];
    NSArray *tokens = @[@"{battery}", @"{time}", @"{date}", @"{device}", @"{ios}"];
    for (NSString *k in keys) {
        NSString *v = [ud stringForKey:k];
        if (!v) continue;
        for (NSString *t in tokens) {
            if ([v containsString:t]) return YES;
        }
    }
    return NO;
}

#pragma mark - Timestamps

- (long long)currentStartTimestampMs {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    double ts = [ud doubleForKey:kRPCStartTime];
    if (ts <= 0) {
        ts = floor([[NSDate date] timeIntervalSince1970] * 1000.0);
        [ud setDouble:ts forKey:kRPCStartTime];
        [ud synchronize];
    }
    return (long long)ts;
}

- (void)resetTimerNow {
    double nowMs = floor([[NSDate date] timeIntervalSince1970] * 1000.0);
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setDouble:nowMs forKey:kRPCStartTime];
    [ud synchronize];
    [self logMessage:@"Activity timer reset to 00:00."];
}

#pragma mark - External Image URL Proxy (Guarded — OFF by default)

- (NSString *)cachedExternalAssetForURL:(NSString *)rawURL {
    NSString *trimmed = crpc_trim(rawURL);
    if (trimmed.length == 0) return nil;
    // Dev Portal asset keys, mp:external/..., spotify:..., twitch:..., youtube:... pass through directly
    if (![trimmed hasPrefix:@"http://"] && ![trimmed hasPrefix:@"https://"]) {
        return trimmed;
    }
    NSDictionary *cache = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kRPCAssetCache];
    NSString *mapped = cache[trimmed];
    if ([mapped isKindOfClass:[NSString class]] && mapped.length > 0) {
        return mapped;
    }
    return nil;
}

- (void)resolveExternalAssetsIfNeededWithCompletion:(void (^)(void))completion {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *appID = crpc_trim([ud stringForKey:kRPCAppID]);
    NSString *token = self.sessionToken;

    NSMutableArray<NSString *> *urlsToResolve = [NSMutableArray array];
    NSString *largeImg = crpc_trim([ud stringForKey:kRPCLargeImage]);
    NSString *smallImg = crpc_trim([ud stringForKey:kRPCSmallImage]);

    if (([largeImg hasPrefix:@"http://"] || [largeImg hasPrefix:@"https://"]) && ![self cachedExternalAssetForURL:largeImg]) {
        [urlsToResolve addObject:largeImg];
    }
    if (([smallImg hasPrefix:@"http://"] || [smallImg hasPrefix:@"https://"]) && ![self cachedExternalAssetForURL:smallImg]) {
        if (![urlsToResolve containsObject:smallImg]) {
            [urlsToResolve addObject:smallImg];
        }
    }

    if (urlsToResolve.count == 0) {
        if (completion) completion();
        return;
    }

    // Avoid bare POST /external-assets REST calls unless user explicitly opts in
    if (![ud boolForKey:kRPCAllowExternalProxy]) {
        [self logMessage:@"Skipped /external-assets call (safety guard). Use asset keys, mp:/spotify: keys, or enable proxy toggle."];
        if (completion) completion();
        return;
    }

    if (!crpc_isDigitsOnly(appID, 15, 22)) {
        [self logMessage:@"Valid numeric App ID required to proxy external https:// image URLs."];
        if (completion) completion();
        return;
    }

    if (token.length < 30) {
        if (completion) completion();
        return;
    }

    NSString *endpoint = [NSString stringWithFormat:@"https://discord.com/api/v9/applications/%@/external-assets", appID];
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!url) {
        if (completion) completion();
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:token forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{ @"urls": urlsToResolve } options:0 error:nil];

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && data) {
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([parsed isKindOfClass:[NSArray class]]) {
                NSMutableDictionary *cache = [([[NSUserDefaults standardUserDefaults] dictionaryForKey:kRPCAssetCache] ?: @{}) mutableCopy];
                for (NSDictionary *item in parsed) {
                    if ([item isKindOfClass:[NSDictionary class]]) {
                        NSString *orig = crpc_str(item[@"url"], @"");
                        NSString *extPath = crpc_str(item[@"external_asset_path"], @"");
                        if (orig.length > 0 && extPath.length > 0) {
                            NSString *formatted = [extPath hasPrefix:@"mp:"] ? extPath : [NSString stringWithFormat:@"mp:%@", extPath];
                            cache[orig] = formatted;
                        }
                    }
                }
                [[NSUserDefaults standardUserDefaults] setObject:cache forKey:kRPCAssetCache];
                [[NSUserDefaults standardUserDefaults] synchronize];
                [self logMessage:@"Resolved external image URL(s)."];
            } else {
                [self logMessage:@"External image proxy returned unexpected response (check App ID)."];
            }
        } else {
            [self logMessage:@"Failed to resolve external image URL."];
        }
        if (completion) completion();
    }] resume];
}

#pragma mark - Payload Builder (3 Text Lines + Optional Editable Party)

- (BOOL)isPartyEnabledInDefaults:(NSUserDefaults *)ud {
    if ([ud objectForKey:kRPCPartyEnabled] != nil) {
        return [ud boolForKey:kRPCPartyEnabled];
    }
    NSInteger pCur = [ud integerForKey:kRPCPartyCurrent];
    NSInteger pMax = [ud integerForKey:kRPCPartyMax];
    return (pCur > 0 && pMax >= pCur);
}

- (NSDictionary *)buildPresenceData {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];

    NSString *name = crpc_clamp(crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCName]]), 128);
    if (name.length == 0) name = @"Custom Activity";

    NSInteger type = [ud integerForKey:kRPCType];
    if (type < 0 || (type > 3 && type != 5)) type = 0;
    NSInteger displayType = [ud integerForKey:kRPCDisplayType];

    NSMutableDictionary *activity = [NSMutableDictionary dictionary];
    activity[@"name"] = name;
    activity[@"type"] = @(type);
    if (displayType == 1 || displayType == 2) {
        activity[@"status_display_type"] = @(displayType);
    }

    long long startMs = [self currentStartTimestampMs];
    double durationMins = [ud doubleForKey:kRPCDurationMins];
    if (durationMins > 0) {
        long long endMs = startMs + (long long)llround(durationMins * 60.0 * 1000.0);
        activity[@"timestamps"] = @{ @"start": @(startMs), @"end": @(endMs) };
    } else {
        activity[@"timestamps"] = @{ @"start": @(startMs) };
    }

    NSString *text1 = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCDetails]]);
    NSString *text2 = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCState]]);
    NSString *text3 = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCLine3]]);
    NSInteger line3Mode = [ud integerForKey:kRPCLine3Mode];

    BOOL partyEnabled = [self isPartyEnabledInDefaults:ud];
    NSInteger partyMode = [ud integerForKey:kRPCPartyMode];
    NSString *partyLabel = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCPartyLabel]]);
    NSInteger pCur = [ud integerForKey:kRPCPartyCurrent];
    NSInteger pMax = [ud integerForKey:kRPCPartyMax];
    BOOL hasPartySize = (partyEnabled && pCur > 0 && pMax >= pCur);

    NSString *finalDetails = text1 ?: @"";
    NSString *finalState   = text2 ?: @"";
    NSString *extraThirdLine = @"";

    if (text3.length > 0) {
        if (line3Mode == 1) {
            finalState = (finalState.length > 0)
                ? [NSString stringWithFormat:@"%@ • %@", finalState, text3]
                : text3;
        } else {
            extraThirdLine = text3;
        }
    }

    if (partyEnabled) {
        if (partyMode == 0) {
            if (finalState.length > 0) {
                finalDetails = (finalDetails.length > 0)
                    ? [NSString stringWithFormat:@"%@ • %@", finalDetails, finalState]
                    : finalState;
            }
            finalState = partyLabel ?: @"";
        } else {
            if (partyLabel.length > 0) {
                finalState = (finalState.length > 0)
                    ? [NSString stringWithFormat:@"%@ • %@", finalState, partyLabel]
                    : partyLabel;
            }
        }
        if (hasPartySize) {
            if (finalState.length == 0) {
                finalState = @" ";
            }
            activity[@"party"] = @{
                @"id": @"crpc_party",
                @"size": @[@(pCur), @(pMax)]
            };
        }
    }

    if (finalDetails.length > 0) {
        activity[@"details"] = crpc_clamp(finalDetails, 128);
        NSString *detailsURL = crpc_validURL([ud stringForKey:kRPCDetailsURL]);
        if (detailsURL) activity[@"details_url"] = detailsURL;
    }

    if (finalState.length > 0) {
        activity[@"state"] = crpc_clamp(finalState, 128);
        NSString *stateURL = crpc_validURL([ud stringForKey:kRPCStateURL]);
        if (stateURL) activity[@"state_url"] = stateURL;
    }

    if (type == 1) {
        NSString *streamURL = crpc_validURL([ud stringForKey:kRPCStreamURL]);
        if (!streamURL) streamURL = @"https://twitch.tv/discord";
        activity[@"url"] = streamURL;
    }

    NSString *platform = [ud stringForKey:kRPCPlatform];
    if (platform.length > 0 && ![platform isEqualToString:@"none"]) {
        activity[@"platform"] = platform;
    }

    NSString *appID = crpc_trim([ud stringForKey:kRPCAppID]);
    if (crpc_isDigitsOnly(appID, 15, 22)) {
        activity[@"application_id"] = appID;
    }

    NSMutableDictionary *assets = [NSMutableDictionary dictionary];
    NSString *largeImg = [self cachedExternalAssetForURL:[ud stringForKey:kRPCLargeImage]];
    NSString *largeText = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCLargeText]]);
    if (largeText.length == 0 && extraThirdLine.length > 0) {
        largeText = extraThirdLine;
    }

    if (largeImg.length > 0) {
        assets[@"large_image"] = crpc_clamp(largeImg, 256);
        NSString *largeURL = crpc_validURL([ud stringForKey:kRPCLargeURL]);
        if (largeURL) assets[@"large_url"] = largeURL;
    }
    if (largeText.length > 0) {
        assets[@"large_text"] = crpc_clamp(largeText, 128);
    }

    NSString *smallImg = [self cachedExternalAssetForURL:[ud stringForKey:kRPCSmallImage]];
    if (smallImg.length > 0) {
        assets[@"small_image"] = crpc_clamp(smallImg, 256);
        NSString *smallText = crpc_trim([self resolveDynamicVariables:[ud stringForKey:kRPCSmallText]]);
        if (smallText.length > 0) assets[@"small_text"] = crpc_clamp(smallText, 128);
        NSString *smallURL = crpc_validURL([ud stringForKey:kRPCSmallURL]);
        if (smallURL) assets[@"small_url"] = smallURL;
    }

    if (assets.count > 0) {
        activity[@"assets"] = assets;
    }

    NSMutableArray *btnLabels = [NSMutableArray array];
    NSMutableArray *btnURLs = [NSMutableArray array];

    NSString *b1L = crpc_clamp(crpc_trim([ud stringForKey:kRPCBtn1Label]), 32);
    NSString *b1U = crpc_validURL([ud stringForKey:kRPCBtn1URL]);
    if (b1L.length > 0 && b1U) {
        [btnLabels addObject:b1L];
        [btnURLs addObject:b1U];
    }

    NSString *b2L = crpc_clamp(crpc_trim([ud stringForKey:kRPCBtn2Label]), 32);
    NSString *b2U = crpc_validURL([ud stringForKey:kRPCBtn2URL]);
    if (b2L.length > 0 && b2U) {
        [btnLabels addObject:b2L];
        [btnURLs addObject:b2U];
    }

    if (btnLabels.count > 0) {
        activity[@"buttons"] = btnLabels;
        activity[@"metadata"] = @{ @"button_urls": btnURLs };
    }

    NSString *onlineStatus = [ud stringForKey:kRPCOnlineStatus];
    if (![onlineStatus isEqualToString:@"online"] &&
        ![onlineStatus isEqualToString:@"idle"] &&
        ![onlineStatus isEqualToString:@"dnd"] &&
        ![onlineStatus isEqualToString:@"invisible"]) {
        onlineStatus = @"online";
    }

    return @{
        @"since": @0,
        @"activities": @[ activity ],
        @"status": onlineStatus,
        @"afk": @([onlineStatus isEqualToString:@"idle"])
    };
}

#pragma mark - Tracked Discord Presences (Lightweight Off-Main Extraction)

- (void)appendSlimUser:(id)userObj intoArray:(NSMutableArray<NSDictionary *> *)outUsers {
    if (![userObj isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *u = (NSDictionary *)userObj;
    NSString *uid = crpc_str(u[@"id"], @"");
    if (uid.length == 0) return;

    NSString *username = crpc_str(u[@"username"], @"");
    NSString *globalName = crpc_str(u[@"global_name"], @"");
    if (username.length == 0 && globalName.length == 0) return;

    NSMutableDictionary *slim = [NSMutableDictionary dictionaryWithCapacity:3];
    slim[@"id"] = uid;
    if (username.length > 0) slim[@"username"] = username;
    if (globalName.length > 0) slim[@"global_name"] = globalName;
    [outUsers addObject:slim];
}

- (void)appendSlimPresence:(id)presObj
                 intoUsers:(NSMutableArray<NSDictionary *> *)outUsers
             intoPresences:(NSMutableArray<NSDictionary *> *)outPresences {
    if (![presObj isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *p = (NSDictionary *)presObj;
    NSString *uid = @"";
    NSDictionary *uObj = [p[@"user"] isKindOfClass:[NSDictionary class]] ? p[@"user"] : nil;
    if (uObj) {
        [self appendSlimUser:uObj intoArray:outUsers];
        uid = crpc_str(uObj[@"id"], @"");
    }
    if (uid.length == 0) {
        uid = crpc_str(p[@"user_id"], @"");
    }
    if (uid.length == 0) return;

    NSArray *acts = [p[@"activities"] isKindOfClass:[NSArray class]] ? p[@"activities"] : @[];
    NSString *status = crpc_str(p[@"status"], @"online");

    NSMutableArray *cleanActs = [NSMutableArray array];
    for (id item in acts) {
        if ([item isKindOfClass:[NSDictionary class]]) {
            [cleanActs addObject:item];
        }
    }

    [outPresences addObject:@{
        @"user_id": uid,
        @"status": status,
        @"activities": cleanActs
    }];
}

- (void)ingestMergedPresences:(id)mergedObj
                    intoUsers:(NSMutableArray<NSDictionary *> *)outUsers
                intoPresences:(NSMutableArray<NSDictionary *> *)outPresences {
    if (![mergedObj isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *merged = (NSDictionary *)mergedObj;

    NSArray *friendsP = [merged[@"friends"] isKindOfClass:[NSArray class]] ? merged[@"friends"] : nil;
    for (id p in friendsP) {
        [self appendSlimPresence:p intoUsers:outUsers intoPresences:outPresences];
    }

    NSArray *guildsP = [merged[@"guilds"] isKindOfClass:[NSArray class]] ? merged[@"guilds"] : nil;
    for (id entry in guildsP) {
        if ([entry isKindOfClass:[NSArray class]]) {
            for (id p in (NSArray *)entry) {
                [self appendSlimPresence:p intoUsers:outUsers intoPresences:outPresences];
            }
        } else if ([entry isKindOfClass:[NSDictionary class]]) {
            [self appendSlimPresence:entry intoUsers:outUsers intoPresences:outPresences];
        }
    }
}

// Runs on NSURLSession's background queue inside @autoreleasepool so the multi-MB READY
// payload is released immediately instead of being copied to the main thread.
- (NSDictionary *)extractSnapshotFromEvent:(NSString *)eventType data:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || eventType.length == 0) return nil;

    NSMutableArray<NSDictionary *> *users = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *presences = [NSMutableArray array];
    NSMutableArray<NSString *> *guildIDs = [NSMutableArray array];
    BOOL replaceGuilds = NO;
    NSUInteger memberChunkCount = 0;

    if ([eventType isEqualToString:@"READY"]) {
        replaceGuilds = YES;
        [self appendSlimUser:d[@"user"] intoArray:users];

        NSArray *rawUsers = [d[@"users"] isKindOfClass:[NSArray class]] ? d[@"users"] : nil;
        for (id u in rawUsers) [self appendSlimUser:u intoArray:users];

        NSArray *rels = [d[@"relationships"] isKindOfClass:[NSArray class]] ? d[@"relationships"] : nil;
        for (id r in rels) {
            if ([r isKindOfClass:[NSDictionary class]]) {
                [self appendSlimUser:((NSDictionary *)r)[@"user"] intoArray:users];
            }
        }

        NSArray *rawPres = [d[@"presences"] isKindOfClass:[NSArray class]] ? d[@"presences"] : nil;
        for (id p in rawPres) [self appendSlimPresence:p intoUsers:users intoPresences:presences];

        [self ingestMergedPresences:d[@"merged_presences"] intoUsers:users intoPresences:presences];

        NSArray *guilds = [d[@"guilds"] isKindOfClass:[NSArray class]] ? d[@"guilds"] : nil;
        for (id gObj in guilds) {
            if (![gObj isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *g = (NSDictionary *)gObj;
            NSString *gid = crpc_str(g[@"id"], @"");
            if (gid.length > 0) [guildIDs addObject:gid];

            NSArray *members = [g[@"members"] isKindOfClass:[NSArray class]] ? g[@"members"] : nil;
            for (id m in members) {
                if ([m isKindOfClass:[NSDictionary class]]) {
                    [self appendSlimUser:((NSDictionary *)m)[@"user"] intoArray:users];
                }
            }
            NSArray *gPres = [g[@"presences"] isKindOfClass:[NSArray class]] ? g[@"presences"] : nil;
            for (id p in gPres) [self appendSlimPresence:p intoUsers:users intoPresences:presences];
        }
    } else if ([eventType isEqualToString:@"READY_SUPPLEMENTAL"]) {
        NSArray *rawUsers = [d[@"users"] isKindOfClass:[NSArray class]] ? d[@"users"] : nil;
        for (id u in rawUsers) [self appendSlimUser:u intoArray:users];

        NSArray *mergedMembers = [d[@"merged_members"] isKindOfClass:[NSArray class]] ? d[@"merged_members"] : nil;
        for (id gList in mergedMembers) {
            if ([gList isKindOfClass:[NSArray class]]) {
                for (id m in (NSArray *)gList) {
                    if ([m isKindOfClass:[NSDictionary class]]) {
                        [self appendSlimUser:((NSDictionary *)m)[@"user"] intoArray:users];
                    }
                }
            }
        }

        NSArray *rawPres = [d[@"presences"] isKindOfClass:[NSArray class]] ? d[@"presences"] : nil;
        for (id p in rawPres) [self appendSlimPresence:p intoUsers:users intoPresences:presences];

        [self ingestMergedPresences:d[@"merged_presences"] intoUsers:users intoPresences:presences];
    } else if ([eventType isEqualToString:@"PRESENCE_UPDATE"]) {
        [self appendSlimPresence:d intoUsers:users intoPresences:presences];
    } else if ([eventType isEqualToString:@"GUILD_MEMBERS_CHUNK"]) {
        NSArray *members = [d[@"members"] isKindOfClass:[NSArray class]] ? d[@"members"] : nil;
        memberChunkCount = members.count;
        for (id m in members) {
            if ([m isKindOfClass:[NSDictionary class]]) {
                [self appendSlimUser:((NSDictionary *)m)[@"user"] intoArray:users];
            }
        }
        NSArray *rawPres = [d[@"presences"] isKindOfClass:[NSArray class]] ? d[@"presences"] : nil;
        for (id p in rawPres) [self appendSlimPresence:p intoUsers:users intoPresences:presences];
    } else {
        return nil;
    }

    return @{
        @"event": eventType,
        @"users": users,
        @"presences": presences,
        @"guild_ids": guildIDs,
        @"replace_guilds": @(replaceGuilds),
        @"member_chunk_count": @(memberChunkCount)
    };
}

- (void)applyPresenceSnapshotOnMain:(NSDictionary *)snapshot {
    if (!snapshot) return;

    NSString *eventType = snapshot[@"event"];
    NSArray *users = snapshot[@"users"];
    NSArray *presences = snapshot[@"presences"];
    NSArray *guildIDs = snapshot[@"guild_ids"];
    BOOL replaceGuilds = [snapshot[@"replace_guilds"] boolValue];

    if (replaceGuilds) {
        [self.knownGuildIDs removeAllObjects];
        [self.knownGuildIDs addObjectsFromArray:guildIDs];
    }

    for (NSDictionary *slim in users) {
        NSString *uid = slim[@"id"];
        if (uid.length == 0) continue;
        NSMutableDictionary *existing = [self.trackedUsers[uid] mutableCopy] ?: [NSMutableDictionary dictionary];
        existing[@"id"] = uid;
        if (slim[@"username"]) existing[@"username"] = slim[@"username"];
        if (slim[@"global_name"]) existing[@"global_name"] = slim[@"global_name"];
        self.trackedUsers[uid] = existing;
    }

    BOOL changed = NO;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSDictionary *p in presences) {
        NSString *uid = p[@"user_id"];
        if (uid.length == 0) continue;
        NSArray *cleanActs = p[@"activities"];
        if (cleanActs.count == 0) {
            if (self.trackedPresences[uid]) {
                [self.trackedPresences removeObjectForKey:uid];
                changed = YES;
            }
        } else {
            self.trackedPresences[uid] = @{
                @"user_id": uid,
                @"status": p[@"status"] ?: @"online",
                @"activities": cleanActs,
                @"updated_at": @(now)
            };
            changed = YES;
        }
    }

    if ([eventType isEqualToString:@"READY"]) {
        [self logMessage:[NSString stringWithFormat:@"READY loaded: %lu guild(s), %lu user(s), %lu active presence(s).",
                          (unsigned long)self.knownGuildIDs.count,
                          (unsigned long)self.trackedUsers.count,
                          (unsigned long)self.trackedPresences.count]];
    } else if ([eventType isEqualToString:@"READY_SUPPLEMENTAL"] && presences.count > 0) {
        [self logMessage:[NSString stringWithFormat:@"READY_SUPPLEMENTAL: +%lu presence update(s) (%lu active total).",
                          (unsigned long)presences.count,
                          (unsigned long)self.trackedPresences.count]];
    } else if ([eventType isEqualToString:@"GUILD_MEMBERS_CHUNK"]) {
        NSUInteger mCount = [snapshot[@"member_chunk_count"] unsignedIntegerValue];
        if (mCount > 0 || presences.count > 0) {
            [self logMessage:[NSString stringWithFormat:@"Lookup chunk: %lu member(s), %lu presence(s).",
                              (unsigned long)mCount,
                              (unsigned long)presences.count]];
        }
    }

    if (changed && !self.presenceNotifyScheduled) {
        self.presenceNotifyScheduled = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.presenceNotifyScheduled = NO;
            [[NSNotificationCenter defaultCenter] postNotificationName:kRPCPresencesNotification object:nil];
        });
    }
}

- (NSString *)normalizeCopiedImageAsset:(id)rawVal {
    // Preserve native Discord asset keys (Dev Portal IDs, mp:external/..., spotify:..., twitch:..., youtube:...)
    // so copied artwork displays directly without requiring /external-assets REST calls.
    return crpc_trim(crpc_str(rawVal, @""));
}

- (NSDictionary *)configDictionaryFromDiscordActivity:(NSDictionary *)act onlineStatus:(NSString *)onlineStatus {
    if (![act isKindOfClass:[NSDictionary class]]) return @{};

    NSString *name = crpc_str(act[@"name"], @"");
    NSInteger type = crpc_int(act[@"type"], 0);
    if (type == 4) {
        NSString *customState = crpc_str(act[@"state"], @"");
        if (customState.length > 0) name = customState;
        type = 0;
    }

    NSString *details     = crpc_str(act[@"details"], @"");
    NSString *detailsURL  = crpc_str(act[@"details_url"], @"");
    NSString *state       = crpc_str(act[@"state"], @"");
    NSString *stateURL    = crpc_str(act[@"state_url"], @"");
    NSString *streamURL   = crpc_str(act[@"url"], @"");
    NSString *platform    = crpc_str(act[@"platform"], @"ios");
    NSString *appID       = crpc_str(act[@"application_id"], @"");
    NSInteger displayType = crpc_int(act[@"status_display_type"], 0);

    NSDictionary *assets = [act[@"assets"] isKindOfClass:[NSDictionary class]] ? act[@"assets"] : @{};
    NSString *largeImage = [self normalizeCopiedImageAsset:assets[@"large_image"]];
    NSString *largeText  = crpc_str(assets[@"large_text"], @"");
    NSString *largeURL   = crpc_str(assets[@"large_url"], @"");
    NSString *smallImage = [self normalizeCopiedImageAsset:assets[@"small_image"]];
    NSString *smallText  = crpc_str(assets[@"small_text"], @"");
    NSString *smallURL   = crpc_str(assets[@"small_url"], @"");

    BOOL partyEnabled = NO;
    NSInteger partyCur = 0;
    NSInteger partyMax = 0;
    NSDictionary *party = [act[@"party"] isKindOfClass:[NSDictionary class]] ? act[@"party"] : nil;
    NSArray *pSize = [party[@"size"] isKindOfClass:[NSArray class]] ? party[@"size"] : nil;
    if (pSize.count >= 2) {
        partyCur = crpc_int(pSize[0], 0);
        partyMax = crpc_int(pSize[1], 0);
        if (partyCur > 0 && partyMax >= partyCur) {
            partyEnabled = YES;
        }
    }

    NSString *btn1L = @"", *btn1U = @"", *btn2L = @"", *btn2U = @"";
    NSArray *buttons = [act[@"buttons"] isKindOfClass:[NSArray class]] ? act[@"buttons"] : nil;
    NSDictionary *meta = [act[@"metadata"] isKindOfClass:[NSDictionary class]] ? act[@"metadata"] : nil;
    NSArray *btnURLs = [meta[@"button_urls"] isKindOfClass:[NSArray class]] ? meta[@"button_urls"] : nil;
    if (buttons.count >= 1) {
        id b0 = buttons[0];
        if ([b0 isKindOfClass:[NSString class]]) btn1L = b0;
        else if ([b0 isKindOfClass:[NSDictionary class]]) {
            btn1L = crpc_str(b0[@"label"], @"");
            btn1U = crpc_str(b0[@"url"], @"");
        }
    }
    if (btnURLs.count >= 1) btn1U = crpc_str(btnURLs[0], btn1U);
    if (buttons.count >= 2) {
        id b1 = buttons[1];
        if ([b1 isKindOfClass:[NSString class]]) btn2L = b1;
        else if ([b1 isKindOfClass:[NSDictionary class]]) {
            btn2L = crpc_str(b1[@"label"], @"");
            btn2U = crpc_str(b1[@"url"], @"");
        }
    }
    if (btnURLs.count >= 2) btn2U = crpc_str(btnURLs[1], btn2U);

    double durationMins = 0;
    NSDictionary *ts = [act[@"timestamps"] isKindOfClass:[NSDictionary class]] ? act[@"timestamps"] : nil;
    if (ts) {
        double s = crpc_double(ts[@"start"], 0);
        double e = crpc_double(ts[@"end"], 0);
        if (s > 0 && e > s) {
            durationMins = round((e - s) / 60000.0);
        }
    }

    NSString *line3 = (type == 2 || type == 3) ? largeText : @"";
    NSString *statusStr = (onlineStatus.length > 0 && ![onlineStatus isEqualToString:@"offline"]) ? onlineStatus : @"online";

    return @{
        @"name":          name,
        @"details":       details,
        @"details_url":   detailsURL,
        @"state":         state,
        @"state_url":     stateURL,
        @"line3":         line3,
        @"line3_mode":    @0,
        @"type":          @(type),
        @"display_type":  @(displayType),
        @"online_status": statusStr,
        @"platform":      platform,
        @"stream_url":    streamURL,
        @"app_id":        appID,
        @"large_image":   largeImage,
        @"large_text":    largeText,
        @"large_url":     largeURL,
        @"small_image":   smallImage,
        @"small_text":    smallText,
        @"small_url":     smallURL,
        @"party_enabled": @(partyEnabled),
        @"party_label":   @"",
        @"party_mode":    @1,
        @"party_current": @(partyCur),
        @"party_max":     @(partyMax),
        @"btn1_label":    btn1L,
        @"btn1_url":      btn1U,
        @"btn2_label":    btn2L,
        @"btn2_url":      btn2U,
        @"duration_mins": @(durationMins)
    };
}

- (NSArray<NSDictionary *> *)allDetectedActivityEntries {
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    NSArray *keys = [self.trackedPresences allKeys];

    for (NSString *uid in keys) {
        NSDictionary *pres = self.trackedPresences[uid];
        NSArray *acts = pres[@"activities"];
        NSString *status = crpc_str(pres[@"status"], @"online");
        NSDictionary *uInfo = self.trackedUsers[uid];
        NSString *displayName = crpc_str(uInfo[@"global_name"], @"");
        NSString *username = crpc_str(uInfo[@"username"], @"");
        NSString *userLabel = uid;
        if (displayName.length > 0 && username.length > 0) {
            userLabel = [NSString stringWithFormat:@"%@ (@%@)", displayName, username];
        } else if (username.length > 0) {
            userLabel = [NSString stringWithFormat:@"@%@", username];
        } else if (displayName.length > 0) {
            userLabel = displayName;
        }

        for (NSDictionary *act in acts) {
            if (![act isKindOfClass:[NSDictionary class]]) continue;
            NSInteger type = crpc_int(act[@"type"], 0);
            if (type == 4) continue; // Skip plain custom status text
            NSString *actName = crpc_str(act[@"name"], @"Activity");
            [results addObject:@{
                @"user_id": uid,
                @"user_label": userLabel,
                @"status": status,
                @"activity_name": actName,
                @"activity": act,
                @"updated_at": pres[@"updated_at"] ?: @0
            }];
        }
    }

    [results sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"updated_at"] compare:a[@"updated_at"]];
    }];
    return results;
}

- (void)requestPresenceLookupForQuery:(NSString *)query {
    NSString *trimmed = crpc_trim(query);
    if (trimmed.length == 0) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isConnected || !self.wsTask || self.wsTask.state != NSURLSessionTaskStateRunning) {
            self.isConnected = NO;
            self.pendingLookupQuery = trimmed;
            [self startPassiveListenerForCopy];
            return;
        }

        if (self.knownGuildIDs.count == 0) {
            [self logMessage:@"Connected, waiting for server list before searching."];
            return;
        }

        BOOL isNumericID = crpc_isDigitsOnly(trimmed, 15, 22);
        if (isNumericID && self.trackedPresences[trimmed] != nil) {
            [self logMessage:[NSString stringWithFormat:@"User %@ is already in live list.", trimmed]];
            [[NSNotificationCenter defaultCenter] postNotificationName:kRPCPresencesNotification object:nil];
            return;
        }

        self.lookupGen += 1;
        NSInteger myLookupGen = self.lookupGen;
        NSUInteger maxGuilds = MIN(self.knownGuildIDs.count, (NSUInteger)10);
        for (NSUInteger i = 0; i < maxGuilds; i++) {
            NSString *gid = self.knownGuildIDs[i];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                if (!self.isConnected || self.lookupGen != myLookupGen) return;
                if (isNumericID && self.trackedPresences[trimmed] != nil) return;
                NSDictionary *d = isNumericID
                    ? @{ @"guild_id": gid, @"user_ids": @[ trimmed ], @"presences": @YES }
                    : @{ @"guild_id": gid, @"query": trimmed, @"limit": @10, @"presences": @YES };
                [self sendJSON:@{ @"op": @8, @"d": d }];
            });
        }
        [self logMessage:[NSString stringWithFormat:@"Searching up to %lu server(s) for '%@'...", (unsigned long)maxGuilds, trimmed]];
    });
}

#pragma mark - Rate-Limited Gateway Messaging (5.0s Debounce Floor)

- (void)schedulePresenceUpdate {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled]) {
            if (!self.passiveListenerActive) {
                [self disconnectForceFreshSession:YES status:@"Disabled"];
            }
            return;
        }

        if (self.fatalCloseHit) {
            [self logMessage:@"Blocked auto-update after fatal close. Tap Apply to retry."];
            return;
        }

        [self resolveExternalAssetsIfNeededWithCompletion:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (![[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled] || self.fatalCloseHit) return;

                if (!self.isConnected || !self.wsTask || self.wsTask.state != NSURLSessionTaskStateRunning) {
                    self.isConnected = NO;
                    [self connectIfEnabled];
                    return;
                }

                NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
                NSTimeInterval elapsed = now - self.lastPresenceSentAt;
                if (elapsed >= 5.0) {
                    [self flushPresenceNow];
                } else {
                    [self.debounceTimer invalidate];
                    NSTimeInterval delay = 5.0 - elapsed;
                    __weak typeof(self) weakSelf = self;
                    self.debounceTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
                        [weakSelf flushPresenceNow];
                    }];
                }
            });
        }];
    });
}

- (void)flushPresenceNow {
    [self.debounceTimer invalidate];
    self.debounceTimer = nil;
    [self.readyPresenceTimer invalidate];
    self.readyPresenceTimer = nil;
    if (!self.isConnected || !self.wsTask || self.wsTask.state != NSURLSessionTaskStateRunning) return;
    if (![[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled]) return;
    self.lastPresenceSentAt = [[NSDate date] timeIntervalSince1970];
    [self sendJSON:@{ @"op": @3, @"d": [self buildPresenceData] }];
    [self updateStatus:@"Connected • Activity Live"];
    [self logMessage:@"Sent Presence Update (Op 3)."];
}

- (void)sendJSON:(NSDictionary *)dict {
    NSURLSessionWebSocketTask *task = self.wsTask;
    if (!task || task.state != NSURLSessionTaskStateRunning || !dict) return;
    NSError *jsonErr = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&jsonErr];
    if (!data || jsonErr) return;
    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!str) return;
    NSURLSessionWebSocketMessage *msg = [[NSURLSessionWebSocketMessage alloc] initWithString:str];
    [task sendMessage:msg completionHandler:^(NSError * _Nullable error) {
        if (error) {
            [self logMessage:[NSString stringWithFormat:@"Send error: %@", error.localizedDescription]];
        }
    }];
}

#pragma mark - Gateway Connection, Resume (Op 6), Watchdog & Fatal-Code Protection

- (void)startPassiveListenerForCopy {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.passiveListenerActive = YES;
        if (!self.isConnected && (!self.isConnecting || !self.wsTask || self.wsTask.state != NSURLSessionTaskStateRunning)) {
            self.isConnecting = NO;
            [self connectIfEnabled];
        }
    });
}

- (void)stopPassiveListenerIfRPCDisabled {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.passiveListenerActive = NO;
        self.pendingLookupQuery = nil;
        self.lookupGen += 1;
        if (![[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled]) {
            [self disconnectForceFreshSession:YES status:@"Scanner stopped"];
        }
    });
}

- (void)connectIfEnabled {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.fatalCloseHit) return;

        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        BOOL rpcEnabled = [ud boolForKey:kRPCEnabled];
        if (!rpcEnabled && !self.passiveListenerActive) {
            [self disconnectForceFreshSession:YES status:@"Disconnected"];
            return;
        }
        if (![self hasValidToken]) {
            [self updateStatus:@"Waiting for token (open any channel)"];
            return;
        }
        if (self.isConnecting) {
            if (self.wsTask && self.wsTask.state == NSURLSessionTaskStateRunning) {
                return;
            }
            self.isConnecting = NO;
        }
        if (self.isConnected && self.wsTask && self.wsTask.state == NSURLSessionTaskStateRunning) {
            return;
        }

        self.isConnected = NO;
        self.isConnecting = YES;
        self.reconnectGen += 1;
        NSInteger connectGen = self.reconnectGen;

        void (^openSocket)(void) = ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.reconnectGen != connectGen ||
                    self.fatalCloseHit ||
                    (![[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled] && !self.passiveListenerActive) ||
                    ![self hasValidToken]) {
                    if (self.reconnectGen == connectGen) self.isConnecting = NO;
                    return;
                }

                // Tear down any lingering previous session/task cleanly before opening a new socket
                [self.heartbeatTimer invalidate];
                self.heartbeatTimer = nil;
                [self.handshakeTimer invalidate];
                self.handshakeTimer = nil;
                if (self.wsTask) {
                    NSURLSessionWebSocketTask *oldTask = self.wsTask;
                    self.wsTask = nil;
                    [oldTask cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
                }
                if (self.session) {
                    NSURLSession *oldSession = self.session;
                    self.session = nil;
                    [oldSession invalidateAndCancel];
                }

                NSString *gatewayBase = (self.sessionID.length > 0 && self.resumeGatewayURL.length > 0)
                    ? self.resumeGatewayURL
                    : @"wss://gateway.discord.gg";
                NSURL *url = crpc_gatewayURLFromBase(gatewayBase);

                [self updateStatus:(self.sessionID.length > 0 ? @"Resuming session..." : @"Connecting to Gateway...")];
                [self logMessage:[NSString stringWithFormat:@"Connecting to %@", url.host ?: @"gateway.discord.gg"]];

                NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
                cfg.waitsForConnectivity = YES;
                self.session = [NSURLSession sessionWithConfiguration:cfg];
                NSURLSessionWebSocketTask *task = [self.session webSocketTaskWithURL:url];
                task.maximumMessageSize = kCRPCMaxWebSocketMessageBytes;
                self.wsTask = task;
                self.awaitingHeartbeatAck = NO;
                [task resume];

                // Handshake watchdog so a silently hung socket never stays stuck on "Connecting..."
                __weak typeof(self) weakSelf = self;
                self.handshakeTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:NO block:^(NSTimer * _Nonnull t) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!strongSelf || strongSelf.wsTask != task || strongSelf.isConnected) return;
                    strongSelf.lastCloseSummary = @"Handshake timed out waiting for READY (30s)";
                    [strongSelf scheduleBackoffReconnectClearSession:YES reason:@"Handshake timed out."];
                }];
                [[NSRunLoop mainRunLoop] addTimer:self.handshakeTimer forMode:NSRunLoopCommonModes];

                [self listenOnTask:task];
            });
        };

        if (rpcEnabled) {
            [self resolveExternalAssetsIfNeededWithCompletion:openSocket];
        } else {
            openSocket();
        }
    });
}

- (void)disconnectForceFreshSession:(BOOL)clearSession {
    [self disconnectForceFreshSession:clearSession status:@"Disconnected"];
}

- (void)disconnectForceFreshSession:(BOOL)clearSession status:(NSString *)statusText {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.reconnectGen += 1;
        self.lookupGen += 1;
        [self.heartbeatTimer invalidate];
        self.heartbeatTimer = nil;
        [self.handshakeTimer invalidate];
        self.handshakeTimer = nil;
        [self.readyPresenceTimer invalidate];
        self.readyPresenceTimer = nil;
        [self.debounceTimer invalidate];
        self.debounceTimer = nil;

        if (self.wsTask) {
            NSURLSessionWebSocketTask *oldTask = self.wsTask;
            self.wsTask = nil;
            [oldTask cancelWithCloseCode:NSURLSessionWebSocketCloseCodeNormalClosure reason:nil];
        }
        if (self.session) {
            NSURLSession *oldSession = self.session;
            self.session = nil;
            [oldSession invalidateAndCancel];
        }
        if (clearSession) {
            self.sessionID = nil;
            self.resumeGatewayURL = nil;
            self.lastSeq = nil;
        }
        self.isConnected = NO;
        self.isConnecting = NO;
        self.awaitingHeartbeatAck = NO;
        if (statusText.length > 0) {
            self.statusText = statusText;
            [[NSNotificationCenter defaultCenter] postNotificationName:kRPCStatusNotification object:nil];
        }
    });
}

- (void)startHeartbeat:(double)intervalMs forTask:(NSURLSessionWebSocketTask *)task {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.wsTask != task) return;
        [self.heartbeatTimer invalidate];
        self.awaitingHeartbeatAck = NO;
        __weak typeof(self) weakSelf = self;
        NSTimeInterval sec = MAX(5.0, intervalMs / 1000.0);
        NSTimer *timer = [NSTimer timerWithTimeInterval:sec repeats:YES block:^(NSTimer * _Nonnull t) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.wsTask != task) {
                [t invalidate];
                return;
            }
            if (strongSelf.awaitingHeartbeatAck) {
                strongSelf.lastCloseSummary = @"Heartbeat ACK missed (zombie connection)";
                [strongSelf scheduleBackoffReconnectClearSession:NO reason:@"Heartbeat ACK missed."];
                return;
            }
            strongSelf.awaitingHeartbeatAck = YES;
            strongSelf.lastHeartbeatSentAt = [[NSDate date] timeIntervalSince1970];
            id seq = strongSelf.lastSeq ?: [NSNull null];
            [strongSelf sendJSON:@{ @"op": @1, @"d": seq }];
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        self.heartbeatTimer = timer;
    });
}

- (void)sendIdentifyOrResume {
    NSString *token = self.sessionToken;
    if (token.length < 30) return;

    if (self.sessionID.length > 0 && self.lastSeq != nil) {
        NSDictionary *resume = @{
            @"op": @6,
            @"d": @{
                @"token": token,
                @"session_id": self.sessionID,
                @"seq": self.lastSeq
            }
        };
        [self sendJSON:resume];
        [self logMessage:@"Sent Gateway Resume (Op 6)."];
    } else {
        NSString *sysVer = [UIDevice currentDevice].systemVersion ?: @"16.0";
        NSString *locale = [NSLocale preferredLanguages].firstObject ?: @"en-US";
        // Presence intentionally omitted from Op 2 Identify — sent via Op 3 shortly after READY
        NSDictionary *d = @{
            @"token": token,
            @"compress": @NO,
            @"properties": @{
                @"os": @"iOS",
                @"browser": @"Discord iOS",
                @"device": @"iPhone",
                @"os_version": sysVer,
                @"system_locale": locale
            }
        };

        [self sendJSON:@{ @"op": @2, @"d": d }];
        BOOL rpcOn = [[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled];
        [self logMessage:(rpcOn ? @"Sent Gateway Identify (Op 2)." : @"Sent Passive Identify (Activity Scanner).")];
    }
}

- (void)scheduleBackoffReconnectClearSession:(BOOL)clearSession reason:(NSString *)reason {
    [self scheduleBackoffReconnectClearSession:clearSession reason:reason baseDelay:15.0];
}

- (void)scheduleBackoffReconnectClearSession:(BOOL)clearSession reason:(NSString *)reason baseDelay:(NSTimeInterval)baseDelay {
    if (self.fatalCloseHit) return;

    if (self.retryCount >= 3) {
        [self disconnectForceFreshSession:clearSession status:@"Paused after 3 retries — tap Apply"];
        [self logMessage:[NSString stringWithFormat:@"%@ (retry cap reached).", reason ?: @"Disconnected"]];
        return;
    }

    BOOL shouldReconnect = ([[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled] || self.passiveListenerActive);
    if (!shouldReconnect) {
        [self disconnectForceFreshSession:clearSession status:@"Disconnected"];
        return;
    }

    NSTimeInterval delay = baseDelay * (1 << self.retryCount);
    self.retryCount += 1;
    [self logMessage:[NSString stringWithFormat:@"%@ Retrying in %.0fs (%ld/3).", reason ?: @"Reconnecting.", delay, (long)self.retryCount]];
    [self disconnectForceFreshSession:clearSession status:[NSString stringWithFormat:@"Reconnecting in %.0fs...", delay]];

    dispatch_async(dispatch_get_main_queue(), ^{
        self.reconnectGen += 1;
        NSInteger scheduledGen = self.reconnectGen;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.fatalCloseHit || strongSelf.reconnectGen != scheduledGen) return;
            if ([[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled] || strongSelf.passiveListenerActive) {
                [strongSelf connectIfEnabled];
            }
        });
    });
}

- (void)listenOnTask:(NSURLSessionWebSocketTask *)task {
    if (!task) return;
    __weak typeof(self) weakSelf = self;
    [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage * _Nullable message, NSError * _Nullable error) {
        @autoreleasepool {
            if (error) {
                NSInteger closeCode = task.closeCode;
                NSString *closeReason = @"";
                if (task.closeReason.length > 0) {
                    NSString *decoded = [[NSString alloc] initWithData:task.closeReason encoding:NSUTF8StringEncoding];
                    if (decoded.length > 0) closeReason = [NSString stringWithFormat:@" [%@]", decoded];
                }
                NSString *errDetail = [NSString stringWithFormat:@"close=%ld, err=%@:%ld%@ %@",
                                       (long)closeCode,
                                       error.domain ?: @"error",
                                       (long)error.code,
                                       closeReason,
                                       error.localizedDescription ?: @""];
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!strongSelf || strongSelf.wsTask != task) return;

                    strongSelf.isConnected = NO;
                    strongSelf.isConnecting = NO;
                    strongSelf.lastCloseSummary = errDetail;
                    [strongSelf logMessage:[NSString stringWithFormat:@"Socket closed (%@)", errDetail]];

                    BOOL fatal = (closeCode == 4004 || closeCode == 4015 || (closeCode >= 4010 && closeCode <= 4014));
                    if (fatal) {
                        strongSelf.fatalCloseHit = YES;
                        strongSelf.passiveListenerActive = NO;
                        strongSelf.pendingLookupQuery = nil;
                        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                        NSString *msg;
                        if (closeCode == 4004) {
                            strongSelf.sessionToken = nil;
                            [ud removeObjectForKey:kRPCToken];
                            [ud setBool:NO forKey:kRPCEnabled];
                            [ud synchronize];
                            msg = @"Stopped: Token rejected (4004)";
                        } else {
                            [ud setBool:NO forKey:kRPCEnabled];
                            [ud synchronize];
                            msg = [NSString stringWithFormat:@"Stopped: Fatal close %ld%@", (long)closeCode, closeReason];
                        }
                        [strongSelf disconnectForceFreshSession:YES status:msg];
                        return;
                    }

                    // Force fresh Op 2 session on invalid seq (4007), session timeout (4009),
                    // unauthenticated (4003), or after a failed Resume attempt.
                    BOOL sessionExpired = (closeCode == 4003 || closeCode == 4007 || closeCode == 4009);
                    BOOL forceFresh = sessionExpired || (strongSelf.retryCount >= 1 && strongSelf.sessionID.length > 0);
                    NSTimeInterval baseDelay = (closeCode == 4008) ? 60.0 : 15.0; // Respect 4008 rate limit
                    NSString *why = (closeCode == 4008)
                        ? @"Rate limited (4008)."
                        : (sessionExpired ? [NSString stringWithFormat:@"Session reset (%ld).", (long)closeCode]
                                          : (forceFresh ? @"Resume failed, starting fresh." : @"Socket disconnected."));
                    [strongSelf scheduleBackoffReconnectClearSession:forceFresh reason:why baseDelay:baseDelay];
                });
                return;
            }

            NSInteger op = -1;
            NSNumber *seqVal = nil;
            NSString *eventType = nil;
            NSString *readySessionID = nil;
            NSString *readyResumeURL = nil;
            BOOL resumableInvalid = NO;
            NSDictionary *snapshot = nil;
            NSString *parseErrMsg = nil;

            __strong typeof(weakSelf) bgSelf = weakSelf;
            if (!bgSelf || bgSelf.wsTask != task) return;

            NSData *rawData = (message.type == NSURLSessionWebSocketMessageTypeString)
                ? [message.string dataUsingEncoding:NSUTF8StringEncoding]
                : message.data;

            if (rawData) {
                NSError *parseErr = nil;
                id parsed = [NSJSONSerialization JSONObjectWithData:rawData options:0 error:&parseErr];
                if ([parsed isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *json = (NSDictionary *)parsed;
                    op = crpc_int(json[@"op"], -1);
                    id s = json[@"s"];
                    if (s && ![s isKindOfClass:[NSNull class]]) {
                        seqVal = s;
                    }
                    eventType = crpc_str(json[@"t"], nil);
                    id dObj = json[@"d"];
                    if (op == 10 && [dObj isKindOfClass:[NSDictionary class]]) {
                        double interval = crpc_double(((NSDictionary *)dObj)[@"heartbeat_interval"], 0);
                        snapshot = @{ @"heartbeat_interval": @(interval) };
                    } else if (op == 9) {
                        resumableInvalid = crpc_bool(dObj, NO);
                    } else if (op == 0 && [dObj isKindOfClass:[NSDictionary class]]) {
                        NSDictionary *d = (NSDictionary *)dObj;
                        if ([eventType isEqualToString:@"READY"]) {
                            readySessionID = crpc_str(d[@"session_id"], nil);
                            readyResumeURL = crpc_str(d[@"resume_gateway_url"], nil);
                        }
                        snapshot = [bgSelf extractSnapshotFromEvent:eventType data:d];
                    }
                } else if (parseErr) {
                    parseErrMsg = [NSString stringWithFormat:@"JSON parse error (%lu bytes): %@",
                                   (unsigned long)rawData.length, parseErr.localizedDescription];
                }
            }

            // Huge rawData/json is now out of scope for the main-queue dispatch block
            BOOL stopListening = (op == 7 || op == 9);

            if (parseErrMsg) {
                [bgSelf logMessage:parseErrMsg];
            }

            if (op >= 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!strongSelf || strongSelf.wsTask != task) return;

                    if (seqVal != nil) {
                        strongSelf.lastSeq = seqVal;
                    }

                    if (op == 10) {
                        double interval = crpc_double(snapshot[@"heartbeat_interval"], 0);
                        if (interval > 0) [strongSelf startHeartbeat:interval forTask:task];
                        [strongSelf sendIdentifyOrResume];
                    } else if (op == 11) {
                        strongSelf.awaitingHeartbeatAck = NO;
                        if (strongSelf.lastHeartbeatSentAt > 0) {
                            strongSelf.lastPingMs = (NSInteger)llround(([[NSDate date] timeIntervalSince1970] - strongSelf.lastHeartbeatSentAt) * 1000.0);
                        }
                    } else if (op == 1) {
                        id s = strongSelf.lastSeq ?: [NSNull null];
                        [strongSelf sendJSON:@{ @"op": @1, @"d": s }];
                    } else if (op == 0) {
                        if (snapshot) {
                            [strongSelf applyPresenceSnapshotOnMain:snapshot];
                        }

                        if ([eventType isEqualToString:@"READY"]) {
                            [strongSelf.handshakeTimer invalidate];
                            strongSelf.handshakeTimer = nil;
                            strongSelf.isConnecting = NO;
                            strongSelf.isConnected = YES;
                            strongSelf.retryCount = 0;
                            strongSelf.lastCloseSummary = nil;
                            if (readySessionID) strongSelf.sessionID = readySessionID;
                            if (readyResumeURL) strongSelf.resumeGatewayURL = readyResumeURL;

                            BOOL rpcOn = [[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled];
                            [strongSelf updateStatus:(rpcOn ? @"Connected • Syncing Activity..." : @"Scanner Connected")];

                            if (rpcOn) {
                                // Brief 1.2s settle after READY before sending Op 3
                                [strongSelf.readyPresenceTimer invalidate];
                                __weak typeof(strongSelf) innerWeak = strongSelf;
                                strongSelf.readyPresenceTimer = [NSTimer scheduledTimerWithTimeInterval:1.2 repeats:NO block:^(NSTimer * _Nonnull t) {
                                    [innerWeak flushPresenceNow];
                                }];
                            }
                            if (strongSelf.pendingLookupQuery.length > 0) {
                                NSString *pending = [strongSelf.pendingLookupQuery copy];
                                strongSelf.pendingLookupQuery = nil;
                                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                                    [strongSelf requestPresenceLookupForQuery:pending];
                                });
                            }
                        } else if ([eventType isEqualToString:@"RESUMED"]) {
                            [strongSelf.handshakeTimer invalidate];
                            strongSelf.handshakeTimer = nil;
                            strongSelf.isConnecting = NO;
                            strongSelf.isConnected = YES;
                            strongSelf.retryCount = 0;
                            strongSelf.lastCloseSummary = nil;
                            [strongSelf updateStatus:@"Connected • Session Resumed"];
                            [strongSelf logMessage:@"Gateway Session Resumed."];
                            if ([[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled]) {
                                [strongSelf flushPresenceNow];
                            }
                        }
                    } else if (op == 7) {
                        strongSelf.lastCloseSummary = @"Gateway requested reconnect (Op 7)";
                        [strongSelf scheduleBackoffReconnectClearSession:NO reason:@"Gateway requested reconnect (Op 7)."];
                    } else if (op == 9) {
                        strongSelf.lastCloseSummary = [NSString stringWithFormat:@"Invalid Session (Op 9, resumable=%d)", resumableInvalid];
                        [strongSelf scheduleBackoffReconnectClearSession:!resumableInvalid
                                                                  reason:[NSString stringWithFormat:@"Invalid Session (Op 9, resumable=%d).", resumableInvalid]];
                    }
                });
            }

            if (!stopListening) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf && strongSelf.wsTask == task) {
                    [strongSelf listenOnTask:task];
                }
            }
        }
    }];
}

#pragma mark - Config Serialization, Presets & Auto-Rotation

- (NSDictionary *)currentConfigDictionary {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    return @{
        @"name":          [ud stringForKey:kRPCName] ?: @"",
        @"details":       [ud stringForKey:kRPCDetails] ?: @"",
        @"details_url":   [ud stringForKey:kRPCDetailsURL] ?: @"",
        @"state":         [ud stringForKey:kRPCState] ?: @"",
        @"state_url":     [ud stringForKey:kRPCStateURL] ?: @"",
        @"line3":         [ud stringForKey:kRPCLine3] ?: @"",
        @"line3_mode":    @([ud integerForKey:kRPCLine3Mode]),
        @"type":          @([ud integerForKey:kRPCType]),
        @"display_type":  @([ud integerForKey:kRPCDisplayType]),
        @"online_status": [ud stringForKey:kRPCOnlineStatus] ?: @"online",
        @"platform":      [ud stringForKey:kRPCPlatform] ?: @"ios",
        @"stream_url":    [ud stringForKey:kRPCStreamURL] ?: @"",
        @"app_id":        [ud stringForKey:kRPCAppID] ?: @"",
        @"large_image":   [ud stringForKey:kRPCLargeImage] ?: @"",
        @"large_text":    [ud stringForKey:kRPCLargeText] ?: @"",
        @"large_url":     [ud stringForKey:kRPCLargeURL] ?: @"",
        @"small_image":   [ud stringForKey:kRPCSmallImage] ?: @"",
        @"small_text":    [ud stringForKey:kRPCSmallText] ?: @"",
        @"small_url":     [ud stringForKey:kRPCSmallURL] ?: @"",
        @"party_enabled": @([self isPartyEnabledInDefaults:ud]),
        @"party_label":   [ud stringForKey:kRPCPartyLabel] ?: @"",
        @"party_mode":    @([ud integerForKey:kRPCPartyMode]),
        @"party_current": @([ud integerForKey:kRPCPartyCurrent]),
        @"party_max":     @([ud integerForKey:kRPCPartyMax]),
        @"btn1_label":    [ud stringForKey:kRPCBtn1Label] ?: @"",
        @"btn1_url":      [ud stringForKey:kRPCBtn1URL] ?: @"",
        @"btn2_label":    [ud stringForKey:kRPCBtn2Label] ?: @"",
        @"btn2_url":      [ud stringForKey:kRPCBtn2URL] ?: @"",
        @"duration_mins": @([ud doubleForKey:kRPCDurationMins])
    };
}

- (void)applyConfigDictionary:(NSDictionary *)rawDict preserveTimer:(BOOL)preserveTimer {
    if (![rawDict isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *dict = rawDict;
    if ([rawDict[@"assets"] isKindOfClass:[NSDictionary class]] ||
        [rawDict[@"party"] isKindOfClass:[NSDictionary class]] ||
        [rawDict[@"application_id"] isKindOfClass:[NSString class]]) {
        dict = [self configDictionaryFromDiscordActivity:rawDict onlineStatus:@"online"];
    }

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];

    [ud setObject:crpc_str(dict[@"name"], @"") forKey:kRPCName];
    [ud setObject:crpc_str(dict[@"details"], @"") forKey:kRPCDetails];
    [ud setObject:crpc_str(dict[@"details_url"], @"") forKey:kRPCDetailsURL];
    [ud setObject:crpc_str(dict[@"state"], @"") forKey:kRPCState];
    [ud setObject:crpc_str(dict[@"state_url"], @"") forKey:kRPCStateURL];
    [ud setObject:crpc_str(dict[@"line3"], @"") forKey:kRPCLine3];
    [ud setInteger:crpc_int(dict[@"line3_mode"], 0) forKey:kRPCLine3Mode];
    [ud setInteger:crpc_int(dict[@"type"], 0) forKey:kRPCType];
    [ud setInteger:crpc_int(dict[@"display_type"], 0) forKey:kRPCDisplayType];
    [ud setObject:crpc_str(dict[@"online_status"], @"online") forKey:kRPCOnlineStatus];
    [ud setObject:crpc_str(dict[@"platform"], @"ios") forKey:kRPCPlatform];
    [ud setObject:crpc_str(dict[@"stream_url"], @"") forKey:kRPCStreamURL];

    NSString *incomingAppID = crpc_str(dict[@"app_id"], @"");
    if (incomingAppID.length > 0) {
        [ud setObject:incomingAppID forKey:kRPCAppID];
    }

    [ud setObject:crpc_str(dict[@"large_image"], @"") forKey:kRPCLargeImage];
    [ud setObject:crpc_str(dict[@"large_text"], @"") forKey:kRPCLargeText];
    [ud setObject:crpc_str(dict[@"large_url"], @"") forKey:kRPCLargeURL];
    [ud setObject:crpc_str(dict[@"small_image"], @"") forKey:kRPCSmallImage];
    [ud setObject:crpc_str(dict[@"small_text"], @"") forKey:kRPCSmallText];
    [ud setObject:crpc_str(dict[@"small_url"], @"") forKey:kRPCSmallURL];

    NSInteger pCur = crpc_int(dict[@"party_current"], 0);
    NSInteger pMax = crpc_int(dict[@"party_max"], 0);
    BOOL pEnabled = (dict[@"party_enabled"] != nil && ![dict[@"party_enabled"] isKindOfClass:[NSNull class]])
        ? crpc_bool(dict[@"party_enabled"], NO)
        : (pCur > 0 && pMax >= pCur);
    [ud setBool:pEnabled forKey:kRPCPartyEnabled];
    [ud setObject:crpc_str(dict[@"party_label"], @"") forKey:kRPCPartyLabel];
    [ud setInteger:crpc_int(dict[@"party_mode"], 0) forKey:kRPCPartyMode];
    [ud setInteger:pCur forKey:kRPCPartyCurrent];
    [ud setInteger:pMax forKey:kRPCPartyMax];

    [ud setObject:crpc_str(dict[@"btn1_label"], @"") forKey:kRPCBtn1Label];
    [ud setObject:crpc_str(dict[@"btn1_url"], @"") forKey:kRPCBtn1URL];
    [ud setObject:crpc_str(dict[@"btn2_label"], @"") forKey:kRPCBtn2Label];
    [ud setObject:crpc_str(dict[@"btn2_url"], @"") forKey:kRPCBtn2URL];
    [ud setDouble:crpc_double(dict[@"duration_mins"], 0) forKey:kRPCDurationMins];

    if (!preserveTimer) {
        [self resetTimerNow];
    }
    [ud synchronize];
}

- (void)restartAutomationTimers {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.rotationTimer invalidate];
        self.rotationTimer = nil;
        [self.variableTimer invalidate];
        self.variableTimer = nil;

        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        if (![ud boolForKey:kRPCEnabled]) return;

        __weak typeof(self) weakSelf = self;

        if ([ud boolForKey:kRPCRotateEnabled]) {
            NSArray *presets = [ud arrayForKey:kRPCPresets];
            if (presets.count > 1) {
                NSTimeInterval interval = MAX(20.0, [ud doubleForKey:kRPCRotateInterval]);
                self.rotationTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer * _Nonnull timer) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (!strongSelf || !strongSelf.isConnected || strongSelf.fatalCloseHit) return;
                    NSArray *list = [[NSUserDefaults standardUserDefaults] arrayForKey:kRPCPresets];
                    if (list.count < 2) return;
                    strongSelf.rotationIndex = (strongSelf.rotationIndex + 1) % list.count;
                    NSDictionary *entry = list[strongSelf.rotationIndex];
                    NSDictionary *cfg = entry[@"config"];
                    if ([cfg isKindOfClass:[NSDictionary class]]) {
                        [strongSelf applyConfigDictionary:cfg preserveTimer:YES];
                        [strongSelf schedulePresenceUpdate];
                        [strongSelf logMessage:[NSString stringWithFormat:@"Rotated to preset: %@", entry[@"title"] ?: @"Preset"]];
                    }
                }];
            }
        }

        if ([self usesDynamicVariables]) {
            self.variableTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf.fatalCloseHit) return;
                if ([[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled] && strongSelf.isConnected) {
                    [strongSelf schedulePresenceUpdate];
                }
            }];
        }
    });
}

@end

#pragma mark - Copy Someone's Activity Picker (Manual Scan Only)

@interface CustomRPCCopyActivityViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>

@property (nonatomic, copy) void (^onAppliedConfig)(void);
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIButton *scanButton;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<NSDictionary *> *allEntries;
@property (nonatomic, strong) NSArray<NSDictionary *> *filteredEntries;

@end

@implementation CustomRPCCopyActivityViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Copy Someone's Activity";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                          target:self
                                                                                          action:@selector(closeTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Fetch ID"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(fetchTapped)];

    self.searchBar = [[UISearchBar alloc] init];
    self.searchBar.placeholder = @"Filter or enter User ID / Username";
    self.searchBar.delegate = self;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.searchBar];

    self.hintLabel = [[UILabel alloc] init];
    self.hintLabel.font = [UIFont systemFontOfSize:12];
    self.hintLabel.textColor = [UIColor secondaryLabelColor];
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.hintLabel];

    self.scanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.scanButton.layer.cornerRadius = 8;
    self.scanButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [self.scanButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.scanButton addTarget:self action:@selector(scanButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    self.scanButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.scanButton];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.searchBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.searchBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.searchBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [self.hintLabel.topAnchor constraintEqualToAnchor:self.searchBar.bottomAnchor constant:4],
        [self.hintLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [self.hintLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],

        [self.scanButton.topAnchor constraintEqualToAnchor:self.hintLabel.bottomAnchor constant:6],
        [self.scanButton.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [self.scanButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [self.scanButton.heightAnchor constraintEqualToConstant:36],

        [self.tableView.topAnchor constraintEqualToAnchor:self.scanButton.bottomAnchor constant:6],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:kRPCPresencesNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:kRPCStatusNotification object:nil];

    // Manual connect only — prevents surprise duplicate Gateway sessions
    [self reloadData];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[CustomRPCManager shared] stopPassiveListenerIfRPCDisabled];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)scanButtonTapped {
    CustomRPCManager *mgr = [CustomRPCManager shared];
    if (mgr.isConnected || mgr.isConnecting || [mgr.statusText hasPrefix:@"Reconnecting"]) {
        [mgr stopPassiveListenerIfRPCDisabled];
        if ([[NSUserDefaults standardUserDefaults] boolForKey:kRPCEnabled]) {
            self.hintLabel.text = @"RPC is active, so the connection stays open. Use Fetch ID to search.";
        }
    } else {
        [mgr resetRetryStateForUserAction];
        [mgr startPassiveListenerForCopy];
    }
    [self reloadData];
}

- (void)fetchTapped {
    [self.searchBar resignFirstResponder];
    NSString *q = crpc_trim(self.searchBar.text);
    if (q.length == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lookup User Activity"
                                                                    message:@"Paste a Discord User ID (or username) to fetch their live activity from your shared servers:"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
            tf.placeholder = @"User ID (e.g. 123456789012345678)";
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
            tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Search" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            NSString *val = crpc_trim(ac.textFields.firstObject.text);
            if (val.length > 0) {
                self.searchBar.text = val;
                [[CustomRPCManager shared] resetRetryStateForUserAction];
                [[CustomRPCManager shared] requestPresenceLookupForQuery:val];
                [self reloadData];
            }
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    } else {
        [[CustomRPCManager shared] resetRetryStateForUserAction];
        [[CustomRPCManager shared] requestPresenceLookupForQuery:q];
    }
}

- (void)reloadData {
    CustomRPCManager *mgr = [CustomRPCManager shared];
    self.allEntries = [mgr allDetectedActivityEntries];
    [self applyFilter];

    if (mgr.isConnected || mgr.isConnecting || [mgr.statusText hasPrefix:@"Reconnecting"]) {
        NSString *btnTitle = mgr.isConnected
            ? @"Stop Live Scan"
            : ([mgr.statusText hasPrefix:@"Reconnecting"] ? @"Stop Reconnecting" : @"Connecting... (Tap to Cancel)");
        [self.scanButton setTitle:btnTitle forState:UIControlStateNormal];
        self.scanButton.backgroundColor = [UIColor systemRedColor];
    } else {
        [self.scanButton setTitle:@"Start Live Scan" forState:UIControlStateNormal];
        self.scanButton.backgroundColor = [UIColor systemPurpleColor];
    }

    if (![mgr hasValidToken]) {
        self.hintLabel.text = @"Token missing — open any Discord channel first so an in-memory API token is captured.";
    } else if (mgr.fatalCloseHit) {
        self.hintLabel.text = [NSString stringWithFormat:@"%@ — tap 'Start Live Scan' only after verifying your session.", mgr.statusText];
    } else if ([mgr.statusText hasPrefix:@"Reconnecting"] || [mgr.statusText hasPrefix:@"Paused"]) {
        NSString *detail = mgr.lastCloseSummary.length > 0
            ? [NSString stringWithFormat:@"\nReason: %@", mgr.lastCloseSummary]
            : @"";
        self.hintLabel.text = [NSString stringWithFormat:@"Status: %@%@", mgr.statusText, detail];
    } else if (!mgr.isConnected && !mgr.isConnecting && self.allEntries.count == 0) {
        self.hintLabel.text = @"Tap 'Start Live Scan' or 'Fetch ID' to connect (auto-connect disabled for session safety).";
    } else if (self.allEntries.count == 0) {
        self.hintLabel.text = [NSString stringWithFormat:@"Status: %@ (%lu server(s), %lu user(s)). Waiting for live activities or tap 'Fetch ID'.",
                               mgr.statusText,
                               (unsigned long)mgr.knownGuildIDs.count,
                               (unsigned long)mgr.trackedUsers.count];
    } else {
        self.hintLabel.text = [NSString stringWithFormat:@"%lu live activities found. Tap any row to Copy JSON (name, details, images, party) or Load directly.",
                               (unsigned long)self.allEntries.count];
    }
}

- (void)applyFilter {
    NSString *q = [crpc_trim(self.searchBar.text) lowercaseString];
    if (q.length == 0) {
        self.filteredEntries = self.allEntries;
    } else {
        NSMutableArray *matches = [NSMutableArray array];
        for (NSDictionary *entry in self.allEntries) {
            NSString *uLabel = [crpc_str(entry[@"user_label"], @"") lowercaseString];
            NSString *uid = [crpc_str(entry[@"user_id"], @"") lowercaseString];
            NSString *aName = [crpc_str(entry[@"activity_name"], @"") lowercaseString];
            NSDictionary *act = entry[@"activity"];
            NSString *det = [crpc_str(act[@"details"], @"") lowercaseString];
            NSString *st = [crpc_str(act[@"state"], @"") lowercaseString];
            if ([uLabel containsString:q] || [uid containsString:q] || [aName containsString:q] || [det containsString:q] || [st containsString:q]) {
                [matches addObject:entry];
            }
        }
        self.filteredEntries = matches;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self applyFilter];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    if (crpc_trim(searchBar.text).length > 0) {
        [[CustomRPCManager shared] resetRetryStateForUserAction];
        [[CustomRPCManager shared] requestPresenceLookupForQuery:searchBar.text];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.filteredEntries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ActCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ActCell"];
        cell.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.numberOfLines = 2;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }

    NSDictionary *entry = self.filteredEntries[(NSUInteger)indexPath.row];
    NSDictionary *act = entry[@"activity"];
    NSString *userLabel = entry[@"user_label"] ?: entry[@"user_id"];
    NSString *actName = entry[@"activity_name"] ?: @"Activity";

    NSInteger type = crpc_int(act[@"type"], 0);
    NSString *typeBadge = @"[Playing]";
    if (type == 1) typeBadge = @"[Streaming]";
    else if (type == 2) typeBadge = @"[Listening]";
    else if (type == 3) typeBadge = @"[Watching]";
    else if (type == 5) typeBadge = @"[Competing]";

    NSString *det = crpc_str(act[@"details"], @"");
    NSString *st  = crpc_str(act[@"state"], @"");
    NSDictionary *assets = [act[@"assets"] isKindOfClass:[NSDictionary class]] ? act[@"assets"] : nil;
    BOOL hasImg = (crpc_str(assets[@"large_image"], @"").length > 0);

    NSMutableArray *parts = [NSMutableArray arrayWithObject:typeBadge];
    if (det.length > 0) [parts addObject:det];
    if (st.length > 0) [parts addObject:st];
    if (hasImg) [parts addObject:@"[Image]"];
    if ([act[@"party"] isKindOfClass:[NSDictionary class]]) [parts addObject:@"[Party]"];

    cell.textLabel.text = [NSString stringWithFormat:@"%@ — %@", userLabel, actName];
    cell.detailTextLabel.text = [parts componentsJoinedByString:@" • "];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *entry = self.filteredEntries[(NSUInteger)indexPath.row];
    NSDictionary *act = entry[@"activity"];
    NSString *status = crpc_str(entry[@"status"], @"online");
    NSDictionary *cfg = [[CustomRPCManager shared] configDictionaryFromDiscordActivity:act onlineStatus:status];

    NSString *jsonString = @"{}";
    if ([NSJSONSerialization isValidJSONObject:cfg]) {
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:cfg options:NSJSONWritingPrettyPrinted error:nil];
        if (jsonData) jsonString = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding] ?: @"{}";
    }

    NSString *title = [NSString stringWithFormat:@"%@", entry[@"activity_name"] ?: @"Activity"];
    NSString *msg = [NSString stringWithFormat:@"From %@", entry[@"user_label"] ?: entry[@"user_id"]];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Copy Activity as JSON" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = jsonString;
        self.hintLabel.text = [NSString stringWithFormat:@"Copied '%@' JSON to clipboard! Use Paste JSON anytime.", title];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Load Directly Into My RPC Editor" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[CustomRPCManager shared] applyConfigDictionary:cfg preserveTimer:NO];
        if (self.onAppliedConfig) self.onAppliedConfig();
        [self dismissViewControllerAnimated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"View Full JSON" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UIAlertController *preview = [UIAlertController alertControllerWithTitle:@"Activity JSON"
                                                                         message:jsonString
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [preview addAction:[UIAlertAction actionWithTitle:@"Copy JSON" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull a) {
            [UIPasteboard generalPasteboard].string = jsonString;
            self.hintLabel.text = @"Copied full JSON to clipboard!";
        }]];
        [preview addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:preview animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = tableView;
        sheet.popoverPresentationController.sourceRect = [tableView rectForRowAtIndexPath:indexPath];
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

#pragma mark - Settings UI & Live Preview Card

@interface CustomRPCViewController : UIViewController

@property (nonatomic, strong) NSTimer *previewTickTimer;
@property (nonatomic, strong) UIToolbar *keyboardToolbar;

@property (nonatomic, strong) UIView *previewStatusDot;
@property (nonatomic, strong) UILabel *previewHeaderLabel;
@property (nonatomic, strong) UILabel *previewTitleLabel;
@property (nonatomic, strong) UILabel *previewDetailsLabel;
@property (nonatomic, strong) UILabel *previewStateLabel;
@property (nonatomic, strong) UILabel *previewLine3Label;
@property (nonatomic, strong) UILabel *previewTimerLabel;
@property (nonatomic, strong) UIButton *previewBtn1;
@property (nonatomic, strong) UIButton *previewBtn2;

@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UISegmentedControl *onlineStatusControl;
@property (nonatomic, strong) UISegmentedControl *typeControl;
@property (nonatomic, strong) UISegmentedControl *displayTypeControl;
@property (nonatomic, strong) UISegmentedControl *platformControl;

@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *detailsField;
@property (nonatomic, strong) UITextField *detailsURLField;
@property (nonatomic, strong) UITextField *stateField;
@property (nonatomic, strong) UITextField *stateURLField;
@property (nonatomic, strong) UITextField *line3Field;
@property (nonatomic, strong) UISegmentedControl *line3ModeControl;
@property (nonatomic, strong) UITextField *streamURLField;

@property (nonatomic, strong) UISwitch *partySwitch;
@property (nonatomic, strong) UIStackView *partyControlsStack;
@property (nonatomic, strong) UISegmentedControl *partyModeControl;
@property (nonatomic, strong) UITextField *partyLabelField;
@property (nonatomic, strong) UITextField *partyCurField;
@property (nonatomic, strong) UITextField *partyMaxField;

@property (nonatomic, strong) UITextField *elapsedHoursField;
@property (nonatomic, strong) UITextField *elapsedMinsField;
@property (nonatomic, strong) UITextField *durationMinsField;

@property (nonatomic, strong) UITextField *appIDField;
@property (nonatomic, strong) UITextField *largeImageField;
@property (nonatomic, strong) UITextField *largeTextField;
@property (nonatomic, strong) UITextField *largeURLField;
@property (nonatomic, strong) UITextField *smallImageField;
@property (nonatomic, strong) UITextField *smallTextField;
@property (nonatomic, strong) UITextField *smallURLField;
@property (nonatomic, strong) UISwitch *externalProxySwitch;

@property (nonatomic, strong) UITextField *btn1LabelField;
@property (nonatomic, strong) UITextField *btn1URLField;
@property (nonatomic, strong) UITextField *btn2LabelField;
@property (nonatomic, strong) UITextField *btn2URLField;

@property (nonatomic, strong) UISwitch *rotateSwitch;
@property (nonatomic, strong) UITextField *rotateIntervalField;
@property (nonatomic, strong) UISegmentedControl *triggerControl;
@property (nonatomic, strong) UITextField *manualTokenField;
@property (nonatomic, strong) UILabel *diagnosticsLabel;

@end

@implementation CustomRPCViewController

- (UIToolbar *)sharedKeyboardToolbar {
    if (!self.keyboardToolbar) {
        CGFloat width = (self.view.bounds.size.width > 0) ? self.view.bounds.size.width : 390.0;
        UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, width, 44.0)];
        bar.barStyle = UIBarStyleDefault;
        UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStyleDone target:self action:@selector(dismissKeyboard)];
        bar.items = @[flex, done];
        [bar sizeToFit];
        self.keyboardToolbar = bar;
    }
    return self.keyboardToolbar;
}

- (void)dismissKeyboard {
    [self.view endEditing:YES];
}

- (UITextField *)makeField:(NSString *)placeholder value:(NSString *)val {
    UITextField *tf = [[UITextField alloc] init];
    tf.placeholder = placeholder;
    tf.text = val;
    tf.borderStyle = UITextBorderStyleRoundedRect;
    tf.font = [UIFont systemFontOfSize:14];
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.inputAccessoryView = [self sharedKeyboardToolbar];
    [tf.heightAnchor constraintEqualToConstant:38].active = YES;
    [tf addTarget:self action:@selector(updateLivePreview) forControlEvents:UIControlEventEditingChanged];
    return tf;
}

- (UILabel *)makeSectionHeader:(NSString *)text {
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = text;
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    lbl.textColor = [UIColor secondaryLabelColor];
    lbl.numberOfLines = 0;
    return lbl;
}

- (UIView *)buildLivePreviewCard {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];
    card.layer.cornerRadius = 14;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;

    UIStackView *vStack = [[UIStackView alloc] init];
    vStack.axis = UILayoutConstraintAxisVertical;
    vStack.spacing = 6;
    vStack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:vStack];

    [NSLayoutConstraint activateConstraints:@[
        [vStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [vStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
        [vStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [vStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14]
    ]];

    UIStackView *hdrRow = [[UIStackView alloc] init];
    hdrRow.axis = UILayoutConstraintAxisHorizontal;
    hdrRow.spacing = 6;
    hdrRow.alignment = UIStackViewAlignmentCenter;

    self.previewStatusDot = [[UIView alloc] init];
    self.previewStatusDot.layer.cornerRadius = 5;
    self.previewStatusDot.backgroundColor = [UIColor systemGreenColor];
    [self.previewStatusDot.widthAnchor constraintEqualToConstant:10].active = YES;
    [self.previewStatusDot.heightAnchor constraintEqualToConstant:10].active = YES;

    self.previewHeaderLabel = [[UILabel alloc] init];
    self.previewHeaderLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy];
    self.previewHeaderLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];

    [hdrRow addArrangedSubview:self.previewStatusDot];
    [hdrRow addArrangedSubview:self.previewHeaderLabel];
    [vStack addArrangedSubview:hdrRow];

    self.previewTitleLabel = [[UILabel alloc] init];
    self.previewTitleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    self.previewTitleLabel.textColor = [UIColor whiteColor];
    [vStack addArrangedSubview:self.previewTitleLabel];

    self.previewDetailsLabel = [[UILabel alloc] init];
    self.previewDetailsLabel.font = [UIFont systemFontOfSize:13];
    self.previewDetailsLabel.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    self.previewDetailsLabel.numberOfLines = 2;
    [vStack addArrangedSubview:self.previewDetailsLabel];

    self.previewStateLabel = [[UILabel alloc] init];
    self.previewStateLabel.font = [UIFont systemFontOfSize:13];
    self.previewStateLabel.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    self.previewStateLabel.numberOfLines = 2;
    [vStack addArrangedSubview:self.previewStateLabel];

    self.previewLine3Label = [[UILabel alloc] init];
    self.previewLine3Label.font = [UIFont systemFontOfSize:12];
    self.previewLine3Label.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    self.previewLine3Label.numberOfLines = 2;
    [vStack addArrangedSubview:self.previewLine3Label];

    self.previewTimerLabel = [[UILabel alloc] init];
    self.previewTimerLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.previewTimerLabel.textColor = [UIColor colorWithRed:0.35 green:0.78 blue:0.48 alpha:1.0];
    [vStack addArrangedSubview:self.previewTimerLabel];

    self.previewBtn1 = [self makePreviewButton];
    self.previewBtn2 = [self makePreviewButton];
    [vStack addArrangedSubview:self.previewBtn1];
    [vStack addArrangedSubview:self.previewBtn2];

    return card;
}

- (UIButton *)makePreviewButton {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.userInteractionEnabled = NO;
    btn.backgroundColor = [UIColor colorWithRed:0.24 green:0.26 blue:0.30 alpha:1.0];
    btn.layer.cornerRadius = 6;
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [btn.heightAnchor constraintEqualToConstant:30].active = YES;
    return btn;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Master Custom RPC";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                          target:self
                                                                                          action:@selector(closeTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Apply"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(applyTapped)];

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-44],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-32]
    ]];

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];

    [stack addArrangedSubview:[self buildLivePreviewCard]];

    UIStackView *enableRow = [[UIStackView alloc] init];
    enableRow.axis = UILayoutConstraintAxisHorizontal;
    enableRow.alignment = UIStackViewAlignmentCenter;
    UILabel *enableLbl = [[UILabel alloc] init];
    enableLbl.text = @"Enable Custom Activity";
    enableLbl.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    self.enableSwitch = [[UISwitch alloc] init];
    self.enableSwitch.on = [ud boolForKey:kRPCEnabled];
    [enableRow addArrangedSubview:enableLbl];
    [enableRow addArrangedSubview:self.enableSwitch];
    [stack addArrangedSubview:enableRow];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.statusLabel.textColor = [UIColor systemBlueColor];
    self.statusLabel.numberOfLines = 0;
    [stack addArrangedSubview:self.statusLabel];

    [stack addArrangedSubview:[self makeSectionHeader:@"COPY SOMEONE'S ACTIVITY, PRESETS & JSON"]];
    UIButton *copySomeoneBtn = [self makeActionButton:@"Copy Someone's Discord Activity (Full JSON)"
                                                color:[UIColor systemPurpleColor]
                                               action:@selector(copySomeoneActivityTapped)];
    [copySomeoneBtn.heightAnchor constraintEqualToConstant:38].active = YES;
    [stack addArrangedSubview:copySomeoneBtn];

    UIStackView *presetBar = [[UIStackView alloc] init];
    presetBar.axis = UILayoutConstraintAxisHorizontal;
    presetBar.distribution = UIStackViewDistributionFillEqually;
    presetBar.spacing = 6;
    [presetBar addArrangedSubview:[self makeActionButton:@"Save Preset" color:[UIColor systemIndigoColor] action:@selector(savePresetTapped)]];
    [presetBar addArrangedSubview:[self makeActionButton:@"Load Preset" color:[UIColor systemBlueColor] action:@selector(loadPresetTapped)]];
    [presetBar addArrangedSubview:[self makeActionButton:@"Copy JSON" color:[UIColor systemTealColor] action:@selector(copyJSONTapped)]];
    [presetBar addArrangedSubview:[self makeActionButton:@"Paste JSON" color:[UIColor systemGrayColor] action:@selector(pasteJSONTapped)]];
    [stack addArrangedSubview:presetBar];

    [stack addArrangedSubview:[self makeSectionHeader:@"ACTIVITY STYLE & ONLINE STATUS"]];
    self.typeControl = [[UISegmentedControl alloc] initWithItems:@[@"Play", @"Stream", @"Listen", @"Watch", @"Compete"]];
    NSInteger savedType = [ud integerForKey:kRPCType];
    self.typeControl.selectedSegmentIndex = (savedType == 5) ? 4 : MIN(MAX(savedType, 0), 3);
    [self.typeControl addTarget:self action:@selector(updateLivePreview) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.typeControl];

    self.onlineStatusControl = [[UISegmentedControl alloc] initWithItems:@[@"Online", @"Idle", @"DND", @"Invisible"]];
    NSString *st = [ud stringForKey:kRPCOnlineStatus] ?: @"online";
    if ([st isEqualToString:@"idle"]) self.onlineStatusControl.selectedSegmentIndex = 1;
    else if ([st isEqualToString:@"dnd"]) self.onlineStatusControl.selectedSegmentIndex = 2;
    else if ([st isEqualToString:@"invisible"]) self.onlineStatusControl.selectedSegmentIndex = 3;
    else self.onlineStatusControl.selectedSegmentIndex = 0;
    [self.onlineStatusControl addTarget:self action:@selector(updateLivePreview) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:self.onlineStatusControl];

    [stack addArrangedSubview:[self makeSectionHeader:@"MEMBER LIST DISPLAY & PLATFORM"]];
    self.displayTypeControl = [[UISegmentedControl alloc] initWithItems:@[@"Show Name", @"Show State", @"Show Details"]];
    self.displayTypeControl.selectedSegmentIndex = MIN(MAX([ud integerForKey:kRPCDisplayType], 0), 2);
    [stack addArrangedSubview:self.displayTypeControl];

    self.platformControl = [[UISegmentedControl alloc] initWithItems:@[@"iOS", @"Desktop", @"PS5", @"Xbox", @"None"]];
    NSString *plat = [ud stringForKey:kRPCPlatform] ?: @"ios";
    if ([plat isEqualToString:@"desktop"]) self.platformControl.selectedSegmentIndex = 1;
    else if ([plat isEqualToString:@"ps5"]) self.platformControl.selectedSegmentIndex = 2;
    else if ([plat isEqualToString:@"xbox"]) self.platformControl.selectedSegmentIndex = 3;
    else if ([plat isEqualToString:@"none"]) self.platformControl.selectedSegmentIndex = 4;
    else self.platformControl.selectedSegmentIndex = 0;
    [stack addArrangedSubview:self.platformControl];

    [stack addArrangedSubview:[self makeSectionHeader:@"TEXT LINES UNDER GAME NAME ({battery}, {time}, {date})"]];
    self.nameField = [self makeField:@"Game / Activity Name" value:[ud stringForKey:kRPCName]];
    self.detailsField = [self makeField:@"Text 1 (Line 1 — Details)" value:[ud stringForKey:kRPCDetails]];
    self.detailsURLField = [self makeField:@"Text 1 Clickable URL (optional https://...)" value:[ud stringForKey:kRPCDetailsURL]];
    self.stateField = [self makeField:@"Text 2 (Line 2 — State)" value:[ud stringForKey:kRPCState]];
    self.stateURLField = [self makeField:@"Text 2 Clickable URL (optional https://...)" value:[ud stringForKey:kRPCStateURL]];
    self.line3Field = [self makeField:@"Text 3 (Line 3 — Extra Text under Name)" value:[ud stringForKey:kRPCLine3]];
    self.line3ModeControl = [[UISegmentedControl alloc] initWithItems:@[@"Line 3 Separate", @"Merge w/ Line 2"]];
    self.line3ModeControl.selectedSegmentIndex = ([ud integerForKey:kRPCLine3Mode] == 1) ? 1 : 0;
    [self.line3ModeControl addTarget:self action:@selector(updateLivePreview) forControlEvents:UIControlEventValueChanged];
    self.streamURLField = [self makeField:@"Twitch / YouTube URL (for Stream style)" value:[ud stringForKey:kRPCStreamURL]];

    [stack addArrangedSubview:self.nameField];
    [stack addArrangedSubview:self.detailsField];
    [stack addArrangedSubview:self.detailsURLField];
    [stack addArrangedSubview:self.stateField];
    [stack addArrangedSubview:self.stateURLField];
    [stack addArrangedSubview:self.line3Field];
    [stack addArrangedSubview:self.line3ModeControl];
    [stack addArrangedSubview:self.streamURLField];

    [stack addArrangedSubview:[self makeSectionHeader:@"PARTY / TEAM ON ACTIVITY (OPTIONAL)"]];
    UIStackView *partyToggleRow = [[UIStackView alloc] init];
    partyToggleRow.axis = UILayoutConstraintAxisHorizontal;
    partyToggleRow.alignment = UIStackViewAlignmentCenter;
    UILabel *partyToggleLbl = [[UILabel alloc] init];
    partyToggleLbl.text = @"Show Party / Team on Activity";
    partyToggleLbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.partySwitch = [[UISwitch alloc] init];
    NSInteger pCur = [ud integerForKey:kRPCPartyCurrent];
    NSInteger pMax = [ud integerForKey:kRPCPartyMax];
    BOOL partyOn = ([ud objectForKey:kRPCPartyEnabled] != nil)
        ? [ud boolForKey:kRPCPartyEnabled]
        : (pCur > 0 && pMax >= pCur);
    self.partySwitch.on = partyOn;
    [self.partySwitch addTarget:self action:@selector(partyToggleChanged) forControlEvents:UIControlEventValueChanged];
    [partyToggleRow addArrangedSubview:partyToggleLbl];
    [partyToggleRow addArrangedSubview:self.partySwitch];
    [stack addArrangedSubview:partyToggleRow];

    self.partyControlsStack = [[UIStackView alloc] init];
    self.partyControlsStack.axis = UILayoutConstraintAxisVertical;
    self.partyControlsStack.spacing = 8;
    self.partyControlsStack.hidden = !partyOn;

    UIStackView *partyQuickRow = [[UIStackView alloc] init];
    partyQuickRow.axis = UILayoutConstraintAxisHorizontal;
    partyQuickRow.distribution = UIStackViewDistributionFillEqually;
    partyQuickRow.spacing = 6;
    NSArray *quickLabels = @[@"In Party", @"In Team", @"In Squad", @"In Lobby", @"None"];
    for (NSString *lbl in quickLabels) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
        [chip setTitle:lbl forState:UIControlStateNormal];
        [chip setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        chip.backgroundColor = [UIColor secondarySystemFillColor];
        chip.layer.cornerRadius = 8;
        chip.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
        [chip.heightAnchor constraintEqualToConstant:30].active = YES;
        [chip addTarget:self action:@selector(partyQuickPresetTapped:) forControlEvents:UIControlEventTouchUpInside];
        [partyQuickRow addArrangedSubview:chip];
    }
    [self.partyControlsStack addArrangedSubview:partyQuickRow];

    self.partyLabelField = [self makeField:@"Party Text (edit to In Team, Solo, anything)" value:[ud stringForKey:kRPCPartyLabel]];
    [self.partyControlsStack addArrangedSubview:self.partyLabelField];

    self.partyModeControl = [[UISegmentedControl alloc] initWithItems:@[@"Party Own Line (Keep Text 2 Separate)", @"Beside Text 2"]];
    self.partyModeControl.selectedSegmentIndex = ([ud integerForKey:kRPCPartyMode] == 1) ? 1 : 0;
    [self.partyModeControl addTarget:self action:@selector(updateLivePreview) forControlEvents:UIControlEventValueChanged];
    [self.partyControlsStack addArrangedSubview:self.partyModeControl];

    UIStackView *partyRow = [[UIStackView alloc] init];
    partyRow.axis = UILayoutConstraintAxisHorizontal;
    partyRow.distribution = UIStackViewDistributionFillEqually;
    partyRow.spacing = 8;
    self.partyCurField = [self makeField:@"Current (e.g. 2, optional)" value:(pCur > 0 ? [NSString stringWithFormat:@"%ld", (long)pCur] : @"")];
    self.partyCurField.keyboardType = UIKeyboardTypeNumberPad;
    self.partyMaxField = [self makeField:@"Max (e.g. 4, optional)" value:(pMax > 0 ? [NSString stringWithFormat:@"%ld", (long)pMax] : @"")];
    self.partyMaxField.keyboardType = UIKeyboardTypeNumberPad;
    [partyRow addArrangedSubview:self.partyCurField];
    [partyRow addArrangedSubview:self.partyMaxField];
    [self.partyControlsStack addArrangedSubview:partyRow];

    [stack addArrangedSubview:self.partyControlsStack];

    [stack addArrangedSubview:[self makeSectionHeader:@"TIMER (LEAVE ELAPSED BLANK TO KEEP RUNNING)"]];
    UIStackView *elapsedRow = [[UIStackView alloc] init];
    elapsedRow.axis = UILayoutConstraintAxisHorizontal;
    elapsedRow.distribution = UIStackViewDistributionFillEqually;
    elapsedRow.spacing = 8;
    self.elapsedHoursField = [self makeField:@"Set Elapsed Hours" value:@""];
    self.elapsedHoursField.keyboardType = UIKeyboardTypeNumberPad;
    self.elapsedMinsField = [self makeField:@"Set Elapsed Mins" value:@""];
    self.elapsedMinsField.keyboardType = UIKeyboardTypeNumberPad;
    [elapsedRow addArrangedSubview:self.elapsedHoursField];
    [elapsedRow addArrangedSubview:self.elapsedMinsField];
    [stack addArrangedSubview:elapsedRow];

    double savedDur = [ud doubleForKey:kRPCDurationMins];
    self.durationMinsField = [self makeField:@"Countdown / Progress Bar Duration in Mins (0 = Off)" value:(savedDur > 0 ? [NSString stringWithFormat:@"%.0f", savedDur] : @"")];
    self.durationMinsField.keyboardType = UIKeyboardTypeNumberPad;
    [stack addArrangedSubview:self.durationMinsField];

    UIButton *resetTimerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [resetTimerBtn setTitle:@"Reset Timer to 00:00 Now" forState:UIControlStateNormal];
    [resetTimerBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    resetTimerBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    resetTimerBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [resetTimerBtn addTarget:self action:@selector(resetTimerTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:resetTimerBtn];

    [stack addArrangedSubview:[self makeSectionHeader:@"APP ID & ARTWORK (ASSET KEYS, mp:, spotify:)"]];
    self.appIDField = [self makeField:@"Discord Application ID (Required for Images & Buttons)" value:[ud stringForKey:kRPCAppID]];
    self.appIDField.keyboardType = UIKeyboardTypeNumberPad;
    self.largeImageField = [self makeField:@"Large Image Asset Key / mp: / spotify: or URL" value:[ud stringForKey:kRPCLargeImage]];
    self.largeTextField  = [self makeField:@"Large Image Hover Text (defaults to Text 3 if blank)" value:[ud stringForKey:kRPCLargeText]];
    self.largeURLField   = [self makeField:@"Large Image Clickable URL (optional)" value:[ud stringForKey:kRPCLargeURL]];
    self.smallImageField = [self makeField:@"Small Badge Asset Key / mp: / spotify: or URL" value:[ud stringForKey:kRPCSmallImage]];
    self.smallTextField  = [self makeField:@"Small Badge Hover Text" value:[ud stringForKey:kRPCSmallText]];
    self.smallURLField   = [self makeField:@"Small Badge Clickable URL (optional)" value:[ud stringForKey:kRPCSmallURL]];
    [stack addArrangedSubview:self.appIDField];
    [stack addArrangedSubview:self.largeImageField];
    [stack addArrangedSubview:self.largeTextField];
    [stack addArrangedSubview:self.largeURLField];
    [stack addArrangedSubview:self.smallImageField];
    [stack addArrangedSubview:self.smallTextField];
    [stack addArrangedSubview:self.smallURLField];

    UIStackView *proxyRow = [[UIStackView alloc] init];
    proxyRow.axis = UILayoutConstraintAxisHorizontal;
    proxyRow.alignment = UIStackViewAlignmentCenter;
    UILabel *proxyLbl = [[UILabel alloc] init];
    proxyLbl.text = @"Allow External URL Proxy (OFF = safer)";
    proxyLbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    proxyLbl.textColor = [UIColor secondaryLabelColor];
    self.externalProxySwitch = [[UISwitch alloc] init];
    self.externalProxySwitch.on = [ud boolForKey:kRPCAllowExternalProxy];
    [proxyRow addArrangedSubview:proxyLbl];
    [proxyRow addArrangedSubview:self.externalProxySwitch];
    [stack addArrangedSubview:proxyRow];

    [stack addArrangedSubview:[self makeSectionHeader:@"CUSTOM BUTTONS (UP TO 2)"]];
    self.btn1LabelField = [self makeField:@"Button 1 Label" value:[ud stringForKey:kRPCBtn1Label]];
    self.btn1URLField   = [self makeField:@"Button 1 URL (https://...)" value:[ud stringForKey:kRPCBtn1URL]];
    self.btn2LabelField = [self makeField:@"Button 2 Label" value:[ud stringForKey:kRPCBtn2Label]];
    self.btn2URLField   = [self makeField:@"Button 2 URL (https://...)" value:[ud stringForKey:kRPCBtn2URL]];
    [stack addArrangedSubview:self.btn1LabelField];
    [stack addArrangedSubview:self.btn1URLField];
    [stack addArrangedSubview:self.btn2LabelField];
    [stack addArrangedSubview:self.btn2URLField];

    [stack addArrangedSubview:[self makeSectionHeader:@"AUTO-ROTATION & MENU GESTURE"]];
    UIStackView *rotRow = [[UIStackView alloc] init];
    rotRow.axis = UILayoutConstraintAxisHorizontal;
    rotRow.alignment = UIStackViewAlignmentCenter;
    UILabel *rotLbl = [[UILabel alloc] init];
    rotLbl.text = @"Auto-Rotate Saved Presets";
    rotLbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.rotateSwitch = [[UISwitch alloc] init];
    self.rotateSwitch.on = [ud boolForKey:kRPCRotateEnabled];
    [rotRow addArrangedSubview:rotLbl];
    [rotRow addArrangedSubview:self.rotateSwitch];
    [stack addArrangedSubview:rotRow];

    double rotSec = [ud doubleForKey:kRPCRotateInterval];
    self.rotateIntervalField = [self makeField:@"Rotation Interval in Seconds (Min 20s)" value:(rotSec >= 20 ? [NSString stringWithFormat:@"%.0f", rotSec] : @"30")];
    self.rotateIntervalField.keyboardType = UIKeyboardTypeNumberPad;
    [stack addArrangedSubview:self.rotateIntervalField];

    self.triggerControl = [[UISegmentedControl alloc] initWithItems:@[@"3-Finger Double Tap", @"Shake iPhone"]];
    self.triggerControl.selectedSegmentIndex = ([ud integerForKey:kRPCTriggerMode] == 1) ? 1 : 0;
    [stack addArrangedSubview:self.triggerControl];

    [stack addArrangedSubview:[self makeSectionHeader:@"TOKEN (IN-MEMORY ONLY) & GATEWAY DIAGNOSTICS"]];
    self.manualTokenField = [self makeField:@"Manual Token Override (Auto-captured if blank)" value:@""];
    self.manualTokenField.secureTextEntry = YES;
    [stack addArrangedSubview:self.manualTokenField];

    self.diagnosticsLabel = [[UILabel alloc] init];
    self.diagnosticsLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    self.diagnosticsLabel.textColor = [UIColor secondaryLabelColor];
    self.diagnosticsLabel.numberOfLines = 0;
    [stack addArrangedSubview:self.diagnosticsLabel];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshDiagnostics) name:kRPCStatusNotification object:nil];
    [self updateLivePreview];
    [self refreshDiagnostics];

    __weak typeof(self) weakSelf = self;
    self.previewTickTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        if (!weakSelf) {
            [timer invalidate];
            return;
        }
        [weakSelf updateLivePreview];
    }];
}

- (void)dealloc {
    [self.previewTickTimer invalidate];
    self.previewTickTimer = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIButton *)makeActionButton:(NSString *)title color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 8;
    btn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    [btn.heightAnchor constraintEqualToConstant:34].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

#pragma mark - Party & Copy Activity Handlers

- (void)partyToggleChanged {
    self.partyControlsStack.hidden = !self.partySwitch.isOn;
    [self updateLivePreview];
}

- (void)partyQuickPresetTapped:(UIButton *)sender {
    NSString *title = [sender titleForState:UIControlStateNormal];
    self.partyLabelField.text = [title isEqualToString:@"None"] ? @"" : title;
    [self updateLivePreview];
}

- (void)copySomeoneActivityTapped {
    CustomRPCCopyActivityViewController *picker = [[CustomRPCCopyActivityViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    picker.onAppliedConfig = ^{
        [weakSelf reloadFieldsFromDefaults];
        [weakSelf showToast:@"Loaded activity into editor! Tap Apply to go live."];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Live Preview & Diagnostics

- (void)updateLivePreview {
    CustomRPCManager *mgr = [CustomRPCManager shared];

    NSArray *headers = @[@"PLAYING A GAME", @"LIVE ON STREAM", @"LISTENING TO", @"WATCHING", @"COMPETING IN"];
    NSInteger idx = MIN(MAX(self.typeControl.selectedSegmentIndex, 0), 4);
    self.previewHeaderLabel.text = headers[idx];

    NSArray *dotColors = @[[UIColor systemGreenColor], [UIColor systemYellowColor], [UIColor systemRedColor], [UIColor systemGrayColor]];
    NSInteger stIdx = MIN(MAX(self.onlineStatusControl.selectedSegmentIndex, 0), 3);
    self.previewStatusDot.backgroundColor = dotColors[stIdx];

    NSString *title = [mgr resolveDynamicVariables:self.nameField.text];
    self.previewTitleLabel.text = (title.length > 0) ? title : @"Custom Activity";

    NSString *text1 = crpc_trim([mgr resolveDynamicVariables:self.detailsField.text]);
    NSString *text2 = crpc_trim([mgr resolveDynamicVariables:self.stateField.text]);
    NSString *text3 = crpc_trim([mgr resolveDynamicVariables:self.line3Field.text]);

    NSString *finalDetails = text1 ?: @"";
    NSString *finalState   = text2 ?: @"";
    NSString *finalLine3   = @"";

    if (text3.length > 0) {
        if (self.line3ModeControl.selectedSegmentIndex == 1) {
            finalState = (finalState.length > 0) ? [NSString stringWithFormat:@"%@ • %@", finalState, text3] : text3;
        } else {
            finalLine3 = text3;
        }
    }

    if (self.partySwitch.isOn) {
        NSString *pLabel = crpc_trim([mgr resolveDynamicVariables:self.partyLabelField.text]);
        if (self.partyModeControl.selectedSegmentIndex == 0) {
            if (finalState.length > 0) {
                finalDetails = (finalDetails.length > 0) ? [NSString stringWithFormat:@"%@ • %@", finalDetails, finalState] : finalState;
            }
            finalState = pLabel ?: @"";
        } else if (pLabel.length > 0) {
            finalState = (finalState.length > 0) ? [NSString stringWithFormat:@"%@ • %@", finalState, pLabel] : pLabel;
        }

        NSInteger pCur = [self.partyCurField.text integerValue];
        NSInteger pMax = [self.partyMaxField.text integerValue];
        if (pCur > 0 && pMax >= pCur) {
            NSString *partyStr = [NSString stringWithFormat:@"(%ld of %ld)", (long)pCur, (long)pMax];
            finalState = (finalState.length > 0) ? [NSString stringWithFormat:@"%@ %@", finalState, partyStr] : partyStr;
        }
    }

    self.previewDetailsLabel.text = finalDetails;
    self.previewDetailsLabel.hidden = (finalDetails.length == 0);

    self.previewStateLabel.text = finalState;
    self.previewStateLabel.hidden = (finalState.length == 0);

    self.previewLine3Label.text = finalLine3;
    self.previewLine3Label.hidden = (finalLine3.length == 0);

    double dur = [self.durationMinsField.text doubleValue];
    if (dur > 0) {
        self.previewTimerLabel.text = [NSString stringWithFormat:@"00:01 / %02d:00", (int)dur];
    } else {
        long long elapsedSec = 0;
        if (self.elapsedHoursField.text.length > 0 || self.elapsedMinsField.text.length > 0) {
            long long hrs = MAX(0, [self.elapsedHoursField.text longLongValue]);
            long long mins = MAX(0, [self.elapsedMinsField.text longLongValue]);
            elapsedSec = (hrs * 3600) + (mins * 60);
        } else {
            long long startMs = [mgr currentStartTimestampMs];
            elapsedSec = MAX(0, (long long)([[NSDate date] timeIntervalSince1970] - (startMs / 1000.0)));
        }
        long long hrs = elapsedSec / 3600;
        long long mins = (elapsedSec % 3600) / 60;
        long long secs = elapsedSec % 60;
        self.previewTimerLabel.text = (hrs > 0)
            ? [NSString stringWithFormat:@"%02lld:%02lld:%02lld elapsed", hrs, mins, secs]
            : [NSString stringWithFormat:@"%02lld:%02lld elapsed", mins, secs];
    }

    NSString *b1 = self.btn1LabelField.text;
    self.previewBtn1.hidden = (b1.length == 0);
    if (b1.length > 0) [self.previewBtn1 setTitle:b1 forState:UIControlStateNormal];

    NSString *b2 = self.btn2LabelField.text;
    self.previewBtn2.hidden = (b2.length == 0);
    if (b2.length > 0) [self.previewBtn2 setTitle:b2 forState:UIControlStateNormal];
}

- (void)refreshDiagnostics {
    CustomRPCManager *mgr = [CustomRPCManager shared];
    NSString *tokState = [mgr hasValidToken] ? @"In-Memory Ready" : @"Missing (open any channel)";
    NSString *pingStr = (mgr.lastPingMs >= 0) ? [NSString stringWithFormat:@"%ld ms", (long)mgr.lastPingMs] : @"--";
    self.statusLabel.text = [NSString stringWithFormat:@"Status: %@  |  Token: %@  |  Ping: %@", mgr.statusText, tokState, pingStr];

    NSArray *recent = [mgr.logs subarrayWithRange:NSMakeRange(0, MIN(mgr.logs.count, (NSUInteger)8))];
    self.diagnosticsLabel.text = (recent.count > 0) ? [recent componentsJoinedByString:@"\n"] : @"No gateway events yet.";
}

#pragma mark - Presets & JSON Actions

- (void)reloadFieldsFromDefaults {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    self.nameField.text = [ud stringForKey:kRPCName];
    self.detailsField.text = [ud stringForKey:kRPCDetails];
    self.detailsURLField.text = [ud stringForKey:kRPCDetailsURL];
    self.stateField.text = [ud stringForKey:kRPCState];
    self.stateURLField.text = [ud stringForKey:kRPCStateURL];
    self.line3Field.text = [ud stringForKey:kRPCLine3];
    self.line3ModeControl.selectedSegmentIndex = ([ud integerForKey:kRPCLine3Mode] == 1) ? 1 : 0;
    self.streamURLField.text = [ud stringForKey:kRPCStreamURL];
    self.appIDField.text = [ud stringForKey:kRPCAppID];
    self.largeImageField.text = [ud stringForKey:kRPCLargeImage];
    self.largeTextField.text = [ud stringForKey:kRPCLargeText];
    self.largeURLField.text = [ud stringForKey:kRPCLargeURL];
    self.smallImageField.text = [ud stringForKey:kRPCSmallImage];
    self.smallTextField.text = [ud stringForKey:kRPCSmallText];
    self.smallURLField.text = [ud stringForKey:kRPCSmallURL];
    self.btn1LabelField.text = [ud stringForKey:kRPCBtn1Label];
    self.btn1URLField.text = [ud stringForKey:kRPCBtn1URL];
    self.btn2LabelField.text = [ud stringForKey:kRPCBtn2Label];
    self.btn2URLField.text = [ud stringForKey:kRPCBtn2URL];

    NSInteger pCur = [ud integerForKey:kRPCPartyCurrent];
    NSInteger pMax = [ud integerForKey:kRPCPartyMax];
    BOOL partyOn = ([ud objectForKey:kRPCPartyEnabled] != nil)
        ? [ud boolForKey:kRPCPartyEnabled]
        : (pCur > 0 && pMax >= pCur);
    self.partySwitch.on = partyOn;
    self.partyControlsStack.hidden = !partyOn;
    self.partyLabelField.text = [ud stringForKey:kRPCPartyLabel];
    self.partyModeControl.selectedSegmentIndex = ([ud integerForKey:kRPCPartyMode] == 1) ? 1 : 0;
    self.partyCurField.text = (pCur > 0) ? [NSString stringWithFormat:@"%ld", (long)pCur] : @"";
    self.partyMaxField.text = (pMax > 0) ? [NSString stringWithFormat:@"%ld", (long)pMax] : @"";

    double dur = [ud doubleForKey:kRPCDurationMins];
    self.durationMinsField.text = (dur > 0) ? [NSString stringWithFormat:@"%.0f", dur] : @"";
    self.elapsedHoursField.text = @"";
    self.elapsedMinsField.text = @"";

    NSInteger savedType = [ud integerForKey:kRPCType];
    self.typeControl.selectedSegmentIndex = (savedType == 5) ? 4 : MIN(MAX(savedType, 0), 3);
    self.displayTypeControl.selectedSegmentIndex = MIN(MAX([ud integerForKey:kRPCDisplayType], 0), 2);

    NSString *st = [ud stringForKey:kRPCOnlineStatus] ?: @"online";
    if ([st isEqualToString:@"idle"]) self.onlineStatusControl.selectedSegmentIndex = 1;
    else if ([st isEqualToString:@"dnd"]) self.onlineStatusControl.selectedSegmentIndex = 2;
    else if ([st isEqualToString:@"invisible"]) self.onlineStatusControl.selectedSegmentIndex = 3;
    else self.onlineStatusControl.selectedSegmentIndex = 0;

    NSString *plat = [ud stringForKey:kRPCPlatform] ?: @"ios";
    if ([plat isEqualToString:@"desktop"]) self.platformControl.selectedSegmentIndex = 1;
    else if ([plat isEqualToString:@"ps5"]) self.platformControl.selectedSegmentIndex = 2;
    else if ([plat isEqualToString:@"xbox"]) self.platformControl.selectedSegmentIndex = 3;
    else if ([plat isEqualToString:@"none"]) self.platformControl.selectedSegmentIndex = 4;
    else self.platformControl.selectedSegmentIndex = 0;

    [self updateLivePreview];
}

- (void)savePresetTapped {
    [self saveUIStateToDefaultsWithoutApplying];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Save Preset"
                                                                message:@"Enter a name for this activity profile:"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
        tf.placeholder = @"e.g. Coding, Gaming, Focus";
        tf.text = self.nameField.text;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *title = ac.textFields.firstObject.text;
        if (title.length == 0) title = @"Unnamed Preset";
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableArray *presets = [([ud arrayForKey:kRPCPresets] ?: @[]) mutableCopy];
        NSDictionary *cfg = [[CustomRPCManager shared] currentConfigDictionary];
        [presets addObject:@{ @"title": title, @"config": cfg }];
        [ud setObject:presets forKey:kRPCPresets];
        [ud synchronize];
        [[CustomRPCManager shared] logMessage:[NSString stringWithFormat:@"Saved preset '%@'.", title]];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)loadPresetTapped {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray *presets = [ud arrayForKey:kRPCPresets];
    if (presets.count == 0) {
        [self showToast:@"No saved presets yet."];
        return;
    }

    __weak typeof(self) weakSelf = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Load or Delete Preset"
                                                                   message:@"Loading keeps your active timer running."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i = 0; i < presets.count; i++) {
        NSDictionary *item = presets[i];
        NSString *title = item[@"title"] ?: @"Preset";
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            NSDictionary *cfg = item[@"config"];
            [[CustomRPCManager shared] applyConfigDictionary:cfg preserveTimer:YES];
            [weakSelf reloadFieldsFromDefaults];
            [[CustomRPCManager shared] schedulePresenceUpdate];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Delete All Presets" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [ud removeObjectForKey:kRPCPresets];
        [ud synchronize];
        [weakSelf showToast:@"All presets cleared."];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)copyJSONTapped {
    [self saveUIStateToDefaultsWithoutApplying];
    NSDictionary *cfg = [[CustomRPCManager shared] currentConfigDictionary];
    if ([NSJSONSerialization isValidJSONObject:cfg]) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:cfg options:NSJSONWritingPrettyPrinted error:nil];
        if (data) {
            [UIPasteboard generalPasteboard].string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            [self showToast:@"Copied JSON config to clipboard."];
        }
    }
}

- (void)pasteJSONTapped {
    NSString *clip = [UIPasteboard generalPasteboard].string;
    if (clip.length == 0) {
        [self showToast:@"Clipboard is empty."];
        return;
    }
    NSData *data = [clip dataUsingEncoding:NSUTF8StringEncoding];
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        [[CustomRPCManager shared] applyConfigDictionary:obj preserveTimer:YES];
        [self reloadFieldsFromDefaults];
        [self showToast:@"Imported JSON config! Tap Apply to go live."];
    } else {
        [self showToast:@"Invalid JSON in clipboard."];
    }
}

- (void)showToast:(NSString *)msg {
    self.statusLabel.text = msg;
}

#pragma mark - Save & Apply

- (void)resetTimerTapped {
    self.elapsedHoursField.text = @"";
    self.elapsedMinsField.text = @"";
    [[CustomRPCManager shared] resetTimerNow];
    [self updateLivePreview];
    [[CustomRPCManager shared] schedulePresenceUpdate];
}

- (void)saveUIStateToDefaultsWithoutApplying {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:self.enableSwitch.isOn forKey:kRPCEnabled];
    [ud setObject:self.nameField.text ?: @"" forKey:kRPCName];
    [ud setObject:self.detailsField.text ?: @"" forKey:kRPCDetails];
    [ud setObject:self.detailsURLField.text ?: @"" forKey:kRPCDetailsURL];
    [ud setObject:self.stateField.text ?: @"" forKey:kRPCState];
    [ud setObject:self.stateURLField.text ?: @"" forKey:kRPCStateURL];
    [ud setObject:self.line3Field.text ?: @"" forKey:kRPCLine3];
    [ud setInteger:self.line3ModeControl.selectedSegmentIndex forKey:kRPCLine3Mode];
    [ud setObject:self.streamURLField.text ?: @"" forKey:kRPCStreamURL];
    [ud setObject:self.appIDField.text ?: @"" forKey:kRPCAppID];
    [ud setObject:self.largeImageField.text ?: @"" forKey:kRPCLargeImage];
    [ud setObject:self.largeTextField.text ?: @"" forKey:kRPCLargeText];
    [ud setObject:self.largeURLField.text ?: @"" forKey:kRPCLargeURL];
    [ud setObject:self.smallImageField.text ?: @"" forKey:kRPCSmallImage];
    [ud setObject:self.smallTextField.text ?: @"" forKey:kRPCSmallText];
    [ud setObject:self.smallURLField.text ?: @"" forKey:kRPCSmallURL];
    [ud setBool:self.externalProxySwitch.isOn forKey:kRPCAllowExternalProxy];
    [ud setObject:self.btn1LabelField.text ?: @"" forKey:kRPCBtn1Label];
    [ud setObject:self.btn1URLField.text ?: @"" forKey:kRPCBtn1URL];
    [ud setObject:self.btn2LabelField.text ?: @"" forKey:kRPCBtn2Label];
    [ud setObject:self.btn2URLField.text ?: @"" forKey:kRPCBtn2URL];

    [ud setBool:self.partySwitch.isOn forKey:kRPCPartyEnabled];
    [ud setObject:self.partyLabelField.text ?: @"" forKey:kRPCPartyLabel];
    [ud setInteger:self.partyModeControl.selectedSegmentIndex forKey:kRPCPartyMode];
    [ud setInteger:[self.partyCurField.text integerValue] forKey:kRPCPartyCurrent];
    [ud setInteger:[self.partyMaxField.text integerValue] forKey:kRPCPartyMax];
    [ud setDouble:[self.durationMinsField.text doubleValue] forKey:kRPCDurationMins];

    NSInteger tIdx = self.typeControl.selectedSegmentIndex;
    [ud setInteger:((tIdx == 4) ? 5 : tIdx) forKey:kRPCType];
    [ud setInteger:self.displayTypeControl.selectedSegmentIndex forKey:kRPCDisplayType];

    NSArray *statuses = @[@"online", @"idle", @"dnd", @"invisible"];
    [ud setObject:statuses[MIN(MAX(self.onlineStatusControl.selectedSegmentIndex, 0), 3)] forKey:kRPCOnlineStatus];

    NSArray *platforms = @[@"ios", @"desktop", @"ps5", @"xbox", @"none"];
    [ud setObject:platforms[MIN(MAX(self.platformControl.selectedSegmentIndex, 0), 4)] forKey:kRPCPlatform];

    [ud setBool:self.rotateSwitch.isOn forKey:kRPCRotateEnabled];
    [ud setDouble:MAX(20.0, [self.rotateIntervalField.text doubleValue]) forKey:kRPCRotateInterval];
    [ud setInteger:self.triggerControl.selectedSegmentIndex forKey:kRPCTriggerMode];

    if (self.manualTokenField.text.length >= 30) {
        [[CustomRPCManager shared] captureToken:self.manualTokenField.text];
    }

    if (self.elapsedHoursField.text.length > 0 || self.elapsedMinsField.text.length > 0) {
        double hrs = MAX(0, [self.elapsedHoursField.text doubleValue]);
        double mins = MAX(0, [self.elapsedMinsField.text doubleValue]);
        double totalSec = (hrs * 3600.0) + (mins * 60.0);
        double customStartMs = floor(([[NSDate date] timeIntervalSince1970] - totalSec) * 1000.0);
        [ud setDouble:customStartMs forKey:kRPCStartTime];
    }

    [ud synchronize];
}

- (void)applyTapped {
    [self dismissKeyboard];
    [self saveUIStateToDefaultsWithoutApplying];
    CustomRPCManager *mgr = [CustomRPCManager shared];
    if (self.enableSwitch.isOn) {
        [mgr resetRetryStateForUserAction];
    }
    [mgr restartAutomationTimers];
    [mgr schedulePresenceUpdate];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)closeTapped {
    [self dismissKeyboard];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Safe Runtime Hooks (Host-Filtered), Shake Trigger & Window Presentation

@interface NSMutableURLRequest (CustomRPCTokenSwizzle)
- (void)crpc_setValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)crpc_addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
- (void)crpc_setAllHTTPHeaderFields:(NSDictionary<NSString *, NSString *> *)headerFields;
@end

@implementation NSMutableURLRequest (CustomRPCTokenSwizzle)

- (void)crpc_setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if ([field isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]]) {
        if ([field caseInsensitiveCompare:@"Authorization"] == NSOrderedSame &&
            crpc_isDiscordAPIRequest(self.URL)) {
            [[CustomRPCManager shared] captureToken:value];
        }
    }
    [self crpc_setValue:value forHTTPHeaderField:field];
}

- (void)crpc_addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if ([field isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]]) {
        if ([field caseInsensitiveCompare:@"Authorization"] == NSOrderedSame &&
            crpc_isDiscordAPIRequest(self.URL)) {
            [[CustomRPCManager shared] captureToken:value];
        }
    }
    [self crpc_addValue:value forHTTPHeaderField:field];
}

- (void)crpc_setAllHTTPHeaderFields:(NSDictionary<NSString *, NSString *> *)headerFields {
    if ([headerFields isKindOfClass:[NSDictionary class]] && crpc_isDiscordAPIRequest(self.URL)) {
        for (NSString *key in headerFields) {
            if ([key isKindOfClass:[NSString class]] && [key caseInsensitiveCompare:@"Authorization"] == NSOrderedSame) {
                id val = headerFields[key];
                if ([val isKindOfClass:[NSString class]]) {
                    [[CustomRPCManager shared] captureToken:(NSString *)val];
                }
            }
        }
    }
    [self crpc_setAllHTTPHeaderFields:headerFields];
}

@end

@interface CustomRPCMenuPresenter : NSObject
+ (instancetype)shared;
- (UIWindow *)activeKeyWindow;
- (void)presentMenuFromTap;
- (void)presentMenuIfNeeded;
@end

@implementation CustomRPCMenuPresenter

+ (instancetype)shared {
    static CustomRPCMenuPresenter *p = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        p = [[CustomRPCMenuPresenter alloc] init];
    });
    return p;
}

- (UIWindow *)activeKeyWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

- (void)presentMenuFromTap {
    if ([[NSUserDefaults standardUserDefaults] integerForKey:kRPCTriggerMode] == 0) {
        [self presentMenuIfNeeded];
    }
}

- (void)presentMenuIfNeeded {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [self activeKeyWindow];
        UIViewController *top = win.rootViewController;
        if (!top) return;
        while (top.presentedViewController) {
            top = top.presentedViewController;
        }
        if (top.isBeingPresented || top.isBeingDismissed) return;
        if ([top isKindOfClass:[UINavigationController class]]) {
            UIViewController *vis = ((UINavigationController *)top).visibleViewController;
            if ([vis isKindOfClass:[CustomRPCViewController class]]) return;
        }
        CustomRPCViewController *vc = [[CustomRPCViewController alloc] init];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [top presentViewController:nav animated:YES completion:nil];
    });
}

@end

@interface UIWindow (CustomRPCShake)
- (void)crpc_motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event;
@end

@implementation UIWindow (CustomRPCShake)
- (void)crpc_motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
    [self crpc_motionEnded:motion withEvent:event];
    if (motion == UIEventSubtypeMotionShake) {
        if ([[NSUserDefaults standardUserDefaults] integerForKey:kRPCTriggerMode] == 1) {
            [[CustomRPCMenuPresenter shared] presentMenuIfNeeded];
        }
    }
}
@end

static const void *kCRPCGestureAttachedKey = &kCRPCGestureAttachedKey;

static void crpc_swizzle(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return;
    Method orig = class_getInstanceMethod(cls, origSel);
    Method swiz = class_getInstanceMethod(cls, swizSel);
    if (orig && swiz) {
        method_exchangeImplementations(orig, swiz);
    }
}

__attribute__((constructor))
static void initializeMasterCustomRPC(void) {
    @autoreleasepool {
        // Immediately wipe any legacy stored token
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        if ([ud objectForKey:kRPCToken] != nil) {
            [ud removeObjectForKey:kRPCToken];
            [ud synchronize];
        }

        crpc_swizzle([NSMutableURLRequest class], @selector(setValue:forHTTPHeaderField:), @selector(crpc_setValue:forHTTPHeaderField:));
        crpc_swizzle([NSMutableURLRequest class], @selector(addValue:forHTTPHeaderField:), @selector(crpc_addValue:forHTTPHeaderField:));
        crpc_swizzle([NSMutableURLRequest class], @selector(setAllHTTPHeaderFields:), @selector(crpc_setAllHTTPHeaderFields:));
        crpc_swizzle([UIWindow class], @selector(motionEnded:withEvent:), @selector(crpc_motionEnded:withEvent:));

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification * _Nonnull note) {
            UIWindow *win = [[CustomRPCMenuPresenter shared] activeKeyWindow];
            if (win && !objc_getAssociatedObject(win, kCRPCGestureAttachedKey)) {
                UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[CustomRPCMenuPresenter shared]
                                                                                      action:@selector(presentMenuFromTap)];
                tap.numberOfTouchesRequired = 3;
                tap.numberOfTapsRequired = 2;
                tap.cancelsTouchesInView = NO;
                [win addGestureRecognizer:tap];
                objc_setAssociatedObject(win, kCRPCGestureAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            // Verify whether an existing socket died in background without auto-connecting
            [[CustomRPCManager shared] verifyConnectionOnForeground];
            [[CustomRPCManager shared] restartAutomationTimers];
        }];
    }
}
