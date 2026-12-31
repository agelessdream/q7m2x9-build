#import <AlipaySDK/AlipaySDK.h>
#import "Hotd0gShim.h"

/// 固定使用官方 SDK 的订单支付入口。回调只转发完成信号，结果正文不出 SDK。
static inline BOOL ACEPayOrder(NSString * _Nonnull order, NSString * _Nonnull scheme, UIWindow * _Nonnull window, void (^ _Nonnull finished)(void)) {
    AlipaySDK *sdk = [AlipaySDK defaultService];
    if (sdk == nil) return NO;
    sdk.targetWindow = window;
    [sdk payOrder:order fromScheme:scheme callback:^(NSDictionary *result) { finished(); }];
    return YES;
}

/// 回跳由支付宝解析；不把 URL 或 SDK 结果作为业务成功凭证。
static inline void ACEPayReturn(NSURL * _Nonnull url) {
    [[AlipaySDK defaultService] processOrderWithPaymentResult:url standbyCallback:nil];
}
