#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ContainerEngine : NSObject
+ (BOOL)patchBinaryToDylib:(NSString *)binaryPath;
+ (BOOL)launchAppAtPath:(NSString *)appFolderPath error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
