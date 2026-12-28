// PPAPIKey.h
// Created by Phat Pham on 2026/05/07.
// Copyright © 2026 Phat Pham. All rights reserved.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PPAPIKey : NSObject

+ (instancetype)shared;
- (void)setToken:(NSString *)token;
- (void)setEN:(BOOL)enable;
- (void)loading:(void (^)(void))execute;
- (void)packageData:(void (^)(id data))completion;
- (void)setVer:(NSString *)ver;

- (NSString *)getDeviceKey;
- (NSString *)getKeyExpire;
- (NSString *)getKeyAmount;
- (NSString *)getDeviceID;
- (NSString *)getAppBundle;
- (void)exitKey;
- (void)copyKey;

@end

NS_ASSUME_NONNULL_END