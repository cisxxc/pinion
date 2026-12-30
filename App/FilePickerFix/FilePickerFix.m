// Goes into apps that are signed with a profile made for another app's identifier. iOS then refuses to
// open the files that people choose in them, without saying so. It does hand over copies, so this has
// the file picker always ask for those.
//
// build.sh turns it into a library, as part of building Pinion.

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

/// Folders can't be copied over, so apps that ask for one are left as they are.
static BOOL WantsFolder(NSArray<UTType *> *types) {
    for (UTType *type in types) {
        if ([type conformsToType:UTTypeFolder]) return YES;
    }
    return NO;
}

static void Swap(Class type, SEL original, SEL replacement) {
    Method one = class_getInstanceMethod(type, original), two = class_getInstanceMethod(type, replacement);
    if (one && two) method_exchangeImplementations(one, two);
}

@implementation UIDocumentPickerViewController (PinionFilePickerFix)

- (instancetype)pinion_initForOpeningContentTypes:(NSArray<UTType *> *)types {
    // Swapped as well, so this is the app's own call with the one difference.
    if (WantsFolder(types)) return [self pinion_initForOpeningContentTypes:types];
    return [self pinion_initForOpeningContentTypes:types asCopy:YES];
}

- (instancetype)pinion_initForOpeningContentTypes:(NSArray<UTType *> *)types asCopy:(BOOL)asCopy {
    return [self pinion_initForOpeningContentTypes:types asCopy:asCopy || !WantsFolder(types)];
}

- (instancetype)pinion_initWithDocumentTypes:(NSArray<NSString *> *)types inMode:(NSUInteger)mode {
    // 1 is open and 0 is import, which makes a copy.
    BOOL wantsFolder = [types containsObject:UTTypeFolder.identifier];
    return [self pinion_initWithDocumentTypes:types inMode:mode == 1 && !wantsFolder ? 0 : mode];
}

@end

@implementation NSURL (PinionFilePickerFix)

/// Apps stop if this says no, but it always does for a file they already have a copy of.
- (BOOL)pinion_startAccessingSecurityScopedResource {
    if ([self pinion_startAccessingSecurityScopedResource]) return YES;
    return self.isFileURL && [NSFileManager.defaultManager isReadableFileAtPath:self.path];
}

@end

__attribute__((constructor)) static void Start(void) {
    Class picker = UIDocumentPickerViewController.class;
    Swap(picker, @selector(initForOpeningContentTypes:), @selector(pinion_initForOpeningContentTypes:));
    Swap(picker, @selector(initForOpeningContentTypes:asCopy:), @selector(pinion_initForOpeningContentTypes:asCopy:));
    Swap(picker, @selector(initWithDocumentTypes:inMode:), @selector(pinion_initWithDocumentTypes:inMode:));
    Swap(NSURL.class, @selector(startAccessingSecurityScopedResource), @selector(pinion_startAccessingSecurityScopedResource));
}
