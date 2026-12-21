#import "ContainerEngine.h"
#import <dlfcn.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>

static NSBundle *sGuestBundle = nil;

@implementation NSBundle (MiniContainerHook)
+ (NSBundle *)mc_mainBundle {
    return sGuestBundle ?: [self mc_mainBundle];
}
@end

@implementation ContainerEngine

+ (BOOL)patchBinaryToDylib:(NSString *)binaryPath {
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:binaryPath];
    if (!data || data.length < sizeof(struct mach_header_64)) return NO;

    struct mach_header_64 *header = (struct mach_header_64 *)data.mutableBytes;
    if (header->magic == MH_MAGIC_64 && header->filetype == MH_EXECUTE) {
        header->filetype = MH_DYLIB;
        return [data writeToFile:binaryPath atomically:YES];
    }
    return (header->filetype == MH_DYLIB);
}

+ (BOOL)launchAppAtPath:(NSString *)appFolderPath error:(NSError **)error {
    NSBundle *targetBundle = [NSBundle bundleWithPath:appFolderPath];
    NSString *execName = targetBundle.infoDictionary[@"CFBundleExecutable"];
    if (!execName) {
        if (error) *error = [NSError errorWithDomain:@"MiniContainer" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Не найден CFBundleExecutable в Info.plist"}];
        return NO;
    }

    NSString *binaryPath = [appFolderPath stringByAppendingPathComponent:execName];

    sGuestBundle = targetBundle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method orig = class_getClassMethod([NSBundle class], @selector(mainBundle));
        Method swiz = class_getClassMethod([NSBundle class], @selector(mc_mainBundle));
        method_exchangeImplementations(orig, swiz);
    });

    void *handle = dlopen([binaryPath UTF8String], RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        NSString *errStr = [NSString stringWithUTF8String:dlerror() ?: "Unknown dlopen error"];
        if (error) *error = [NSError errorWithDomain:@"MiniContainer" code:2 userInfo:@{NSLocalizedDescriptionKey: errStr}];
        return NO;
    }

    int (*guest_main)(int, char **) = (int (*)(int, char **))dlsym(handle, "main");
    if (!guest_main) {
        if (error) *error = [NSError errorWithDomain:@"MiniContainer" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Точка входа main() не найдена"}];
        return NO;
    }

    char *argv[] = {(char *)[binaryPath UTF8String], NULL};
    guest_main(1, argv);
    return YES;
}

@end
