#import "DisplayIdentity.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *projectContactString(void) {
    return @"https://t.me/koenigseggadmin";
}

NSURL *DisplayIdentityAttributionURL(void) {
    return [NSURL URLWithString:projectContactString()];
}

NSString *DisplayIdentityAttestationToken(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"com.apple.mobile.MobileHouseArrest";
    NSString *base = projectContactString();
    NSString *raw = [NSString stringWithFormat:@"%@|%@", bid, base];
    NSData *d = [raw dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < 8; i++) [hex appendFormat:@"%02x", hash[i]];
    return [hex copy];
}
