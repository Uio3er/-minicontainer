а#import "ContainerEngine.h"
#import <dlfcn.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <string.h>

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
    if (header->magic != MH_MAGIC_64) return NO;

    // Проверяем, есть ли уже команда LC_ID_DYLIB
    uint8_t *ptr = (uint8_t *)header + sizeof(struct mach_header_64);
    BOOL hasIdDylib = NO;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *cmd = (struct load_command *)ptr;
        if (cmd->cmd == LC_ID_DYLIB) {
            hasIdDylib = YES;
            break;
        }
        ptr += cmd->cmdsize;
    }

    if (header->filetype == MH_EXECUTE) {
        header->filetype = MH_DYLIB;
    }

    // Если LC_ID_DYLIB отсутствует — добавляем её в конец load commands
    if (!hasIdDylib) {
        const char *installName = "@rpath/GuestApp.dylib";
        uint32_t nameLen = (uint32_t)strlen(installName) + 1;
        uint32_t cmdSize = (sizeof(struct dylib_command) + nameLen + 7) & ~7;

        // Проверяем, хватает ли пустого места перед первой секцией
        uint8_t *endOfCmds = (uint8_t *)header + sizeof(struct mach_header_64) + header->sizeofcmds;
        if ((endOfCmds + cmdSize) > ((uint8_t *)data.mutableBytes + data.length)) {
            return NO;
        }

        struct dylib_command *dylibCmd = (struct dylib_command *)endOfCmds;
        memset(dylibCmd, 0, cmdSize);
        dylibCmd->cmd = LC_ID_DYLIB;
        dylibCmd->cmdsize = cmdSize;
        dylibCmd->dylib.name.offset = sizeof(struct dylib_command);
        dylibCmd->dylib.timestamp = 2;
        dylibCmd->dylib.current_version = 0x10000;
        dylibCmd->dylib.compatibility_version = 0x10000;
        memcpy((uint8_t *)dylibCmd + sizeof(struct dylib_command), installName, nameLen);

        header->ncmds += 1;
        header->sizeofcmds += cmdSize;
    }

    return [data writeToFile:binaryPath atomically:YES];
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
