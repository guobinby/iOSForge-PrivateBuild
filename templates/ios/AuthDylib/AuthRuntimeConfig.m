#import "AuthRuntimeConfig.h"

static const char AUTH_SERVER_URL_SLOT[129] =
    "__ENCRYPTED_URL_PLACEHOLDER_128B________________________________________________________________________________________________";
static const char AUTH_APP_KEY_SLOT[129] =
    "__ENCRYPTED_KEY_PLACEHOLDER_128B________________________________________________________________________________________________";

static NSString *AuthDecodeConfigSlot(const char *slot) {
    NSString *encoded = [[NSString alloc] initWithBytes:slot
                                                 length:128
                                               encoding:NSASCIIStringEncoding];
    if (encoded.length == 0) {
        return @"";
    }

    NSMutableString *base64 = [encoded mutableCopy];
    while ([base64 hasSuffix:@"_"]) {
        [base64 deleteCharactersInRange:NSMakeRange(base64.length - 1, 1)];
    }
    NSData *data = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
    if (data.length != 96) {
        return @"";
    }

    static const uint8_t keys[] = {0x5A, 0x3C, 0x7E, 0x91, 0xB2, 0xD4, 0xF0, 0x1B};
    const uint8_t *input = (const uint8_t *)data.bytes;
    uint8_t output[96];
    for (NSUInteger index = 0; index < 96; index++) {
        output[index] = input[index] ^ keys[index % sizeof(keys)];
    }

    NSUInteger length = 0;
    while (length < 96 && output[length] != 0) {
        length++;
    }
    return [[NSString alloc] initWithBytes:output length:length encoding:NSUTF8StringEncoding] ?: @"";
}

@implementation AuthRuntimeConfig

+ (NSString *)serverURL {
    return AuthDecodeConfigSlot(AUTH_SERVER_URL_SLOT);
}

+ (NSString *)appKey {
    return AuthDecodeConfigSlot(AUTH_APP_KEY_SLOT);
}

@end
