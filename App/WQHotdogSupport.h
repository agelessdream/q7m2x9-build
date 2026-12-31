#import <Foundation/Foundation.h>
#import <stdarg.h>
// Local, non-UI logging sink retained from WQ Files' wq_log contract.
static inline void wq_log(NSString * __unused format, ...) {}
// Copied from WQ Files WQAccessSafety.h (GPL-3.0-or-later).
static inline NSString *WQSiriClientBundleID(NSString *applicationIdentifier, NSString *signingIdentifier) {
    if (applicationIdentifier.length) {
        NSRange dot = [applicationIdentifier rangeOfString:@"."];
        if (dot.location == NSNotFound) return applicationIdentifier;
        NSString *bundle = [applicationIdentifier substringFromIndex:NSMaxRange(dot)];
        return bundle.length ? bundle : nil;
    }
    return signingIdentifier.length ? signingIdentifier : nil;
}
// Embedded ACE has no localization tables; stable English keys are sufficient
// for its diagnostics and never reach the account payload.
static inline NSString *WQLocalized(NSString *key) { return key; }
static inline NSString *WQLocalizedFormat(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *result = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    return result;
}
static inline BOOL WQSiriIDLooksLikeSignulous(NSString *bundleID) {
    if (!bundleID.length) return NO;
    NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:@"^app\\.[a-z]+[0-9]+\\.[a-z]+[0-9]+$" options:0 error:nil];
    return [pattern firstMatchInString:bundleID options:0 range:NSMakeRange(0, bundleID.length)] != nil;
}
