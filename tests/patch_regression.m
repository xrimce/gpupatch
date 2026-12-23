// Isolated Objective-C runtime tests: no driver load and no GPU submission.
#define AP7_X86_LOGIC_ONLY 1
#include "../apple7fix.m"
#undef AP7_X86_LOGIC_ONLY
#define AP7_TESTING 1
#include "../apple7fix.m"

static unsigned checks = 0;
#define CHECK(expr) do { \
    ++checks; \
    if (!(expr)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #expr); return 1; } \
} while (0)

@interface TestBase : NSObject
- (BOOL)supportsFamily:(NSInteger)family;
- (BOOL)supportsFamily:(NSInteger)family withFamilyArray:(const NSInteger *)array count:(NSUInteger)count;
- (NSString *)familyName;
@end
@implementation TestBase
- (BOOL)supportsFamily:(NSInteger)family {
    // Simulate the cached future-family leak and a device without Mac2.
    return (family >= 1001 && family <= 1005) || family == 1010 ||
           family == 1012 || family == 3001 || family == 5002;
}
- (BOOL)supportsFamily:(NSInteger)family withFamilyArray:(const NSInteger *)array count:(NSUInteger)count {
    for (NSUInteger i = 0; array && i < count; ++i)
        if (array[i] == family) return YES;
    return NO;
}
- (NSString *)familyName { return @"original"; }
@end

@interface TestParavirt : TestBase
- (BOOL)hostSupportsFamily:(NSInteger)family;
@end
@implementation TestParavirt
- (BOOL)hostSupportsFamily:(NSInteger)family {
    return (family >= 1001 && family <= 1007) || family == 5001;
}
@end

@interface TestOtherDevice : TestBase @end
@implementation TestOtherDevice @end

@interface TestBadABI : TestBase
- (BOOL)hostSupportsFamily:(int)family;
@end
@implementation TestBadABI
- (BOOL)hostSupportsFamily:(int)family { (void)family; return YES; }
@end

@interface TestLODBase : NSObject
- (BOOL)supportsQueryTextureLOD;
@end
@implementation TestLODBase
- (BOOL)supportsQueryTextureLOD { return NO; }
@end
@interface TestLODChild : TestLODBase @end
@implementation TestLODChild @end
@interface TestLODPeer : TestLODBase @end
@implementation TestLODPeer @end
@interface TestBadLOD : NSObject
- (int)supportsQueryTextureLOD;
@end
@implementation TestBadLOD
- (int)supportsQueryTextureLOD { return 0; }
@end
@interface TestLODOwned : TestLODBase
- (BOOL)supportsQueryTextureLOD;
@end
@implementation TestLODOwned
- (BOOL)supportsQueryTextureLOD { return NO; }
@end

static int lod_regression(BOOL owned) {
    unsetenv("AP7_LOD");
    unsetenv("AP7_X86_INFO_HOST");
    Class target = owned ? [TestLODOwned class] : [TestLODChild class];
    SEL sel = @selector(supportsQueryTextureLOD);
    IMP original = class_getMethodImplementation(target, sel);
    IMP base = class_getMethodImplementation([TestLODBase class], sel);
    CHECK(!install_on_class(target)); // unset: no family or host predicate
    CHECK(class_getMethodImplementation(target, sel) == original);
    const char *disabled[] = {"", "0", "true", "1junk"};
    for (unsigned i = 0; i < sizeof(disabled)/sizeof(*disabled); ++i) {
        setenv("AP7_LOD", disabled[i], 1);
        CHECK(!install_on_class(target));
        CHECK(class_getMethodImplementation(target, sel) == original);
    }
    setenv("AP7_LOD", "1", 1);
    CHECK(!install_on_class([NSObject class])); // missing getter
    IMP bad = class_getMethodImplementation([TestBadLOD class], sel);
    CHECK(!install_on_class([TestBadLOD class])); // wrong getter ABI
    CHECK(class_getMethodImplementation([TestBadLOD class], sel) == bad);
    CHECK(install_on_class(target)); // independent of missing supportsFamily:
    CHECK(!install_on_class(target));
    CHECK(has_own_method(target, sel));
    TestLODBase *device = [target new];
    CHECK([device supportsQueryTextureLOD]);
    CHECK(![[TestLODPeer new] supportsQueryTextureLOD]);
    CHECK(class_getMethodImplementation([TestLODBase class], sel) == base);
    CHECK(!has_own_method(target, @selector(supportsFamily:)));
    unsetenv("AP7_LOD");
    CHECK([device supportsQueryTextureLOD]); // startup opt-in, not live rollback
    printf("PATCH LOD regression PASS owned=%d checks=%u\n", owned, checks);
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        (void)apple7fix_init; // Do not invoke the production constructor.
        if (argc == 2 && !strcmp(argv[1], "--lod")) return lod_regression(NO);
        if (argc == 2 && !strcmp(argv[1], "--lod-owned")) return lod_regression(YES);
        if (argc != 1) return 64;
        unsetenv("AP7_LOD");
        unsetenv("AP7_X86_INFO_HOST");
        for (int64_t family = 1001; family <= 1009; ++family)
            CHECK(ap7_x86_mask_supports(63, family));
        CHECK(!ap7_x86_mask_supports(63, 1010));
        CHECK(!ap7_x86_mask_supports(63, 1011));
        CHECK(!ap7_x86_mask_supports(63, 5001));
        CHECK(!ap7_x86_mask_supports(63, 5002));
        CHECK(!ap7_x86_mask_supports(1u << 5, 1009));
        CHECK(!ap7_x86_mask_supports(1u << 5, 1010));
        CHECK(!ap7_x86_mask_supports((1u << 8) | 63, 1005));
        CHECK(ap7_x86_values_valid(7, 1009, 63, 1, 1, 1));
        CHECK(!ap7_x86_values_valid(7, 1009, 63, 0, 1, 1));
        CHECK(ap7_x86_layout_digest("") == UINT64_C(14695981039346656037));
        unsetenv("AP7_MAX_FAMILY");
        unsetenv("AP7_METAL3");
        unsetenv("AP7_FAMILYNAME");
        CHECK(max_family() == 1005);
        const char *invalid[] = {"", "garbage", "1000", "1012", "1009x", "9999999999999999999999999"};
        for (unsigned i = 0; i < sizeof(invalid)/sizeof(*invalid); ++i) {
            setenv("AP7_MAX_FAMILY", invalid[i], 1);
            CHECK(max_family() == 1005);
        }
        CHECK(!install_on_class(Nil));
        CHECK(!install_on_class([TestBase class])); // Missing host predicate.
        setenv("AP7_X86_INFO_HOST", "1", 1); // opt-in cannot bypass a present bad ABI
        CHECK(!install_on_class([TestBadABI class]));
        unsetenv("AP7_X86_INFO_HOST");
        CHECK(!has_own_method([TestBadABI class], @selector(supportsFamily:)));
        setenv("AP7_MAX_FAMILY", "1009", 1);
        setenv("AP7_FAMILYNAME", "1", 1);
        IMP nameBefore = class_getMethodImplementation([TestBase class], @selector(familyName));
        SEL arraySel = @selector(supportsFamily:withFamilyArray:count:);
        IMP arrayBefore = class_getMethodImplementation([TestParavirt class], arraySel);
        CHECK(install_on_class([TestParavirt class]));
        CHECK(!install_on_class([TestParavirt class])); // No double swizzle.
        CHECK(class_getMethodImplementation([TestBase class], @selector(familyName)) == nameBefore);
        CHECK(class_getMethodImplementation([TestParavirt class], arraySel) == arrayBefore);
        TestParavirt *d = [TestParavirt new];
        TestOtherDevice *other = [TestOtherDevice new];
        CHECK([other.familyName isEqualToString:@"original"]);
        CHECK([d.familyName isEqualToString:@"Apple7"]); // Host maximum, not configured cap.
        CHECK([d supportsFamily:1007]);
        CHECK(![d supportsFamily:1008]);
        CHECK(![d supportsFamily:1010]);
        CHECK(![d supportsFamily:1012]);
        CHECK(![d supportsFamily:2002]); // Preserve the original NO.
        CHECK([d supportsFamily:3001]);
        CHECK(![d supportsFamily:9999]);
        CHECK(![d supportsFamily:5001]);
        setenv("AP7_METAL3", "0", 1);
        CHECK(![d supportsFamily:5001]);
        setenv("AP7_METAL3", "1", 1);
        CHECK([d supportsFamily:5001]);
        CHECK(![d supportsFamily:5002]);
        NSInteger array[] = {1009, 1010};
        CHECK(![d supportsFamily:1005 withFamilyArray:array count:2]);
        CHECK([d supportsFamily:1010 withFamilyArray:array count:2]);
        CHECK(![d supportsFamily:1010 withFamilyArray:array count:0]);
        CHECK(![d supportsFamily:1010 withFamilyArray:NULL count:0]);
        setenv("AP7_MAX_FAMILY", "1003", 1);
        CHECK([d supportsFamily:1003]);
        CHECK(![d supportsFamily:1004]);
        CHECK([d.familyName isEqualToString:@"Apple3"]);
        unsetenv("AP7_MAX_FAMILY");
        CHECK([d supportsFamily:1005]);
        CHECK(![d supportsFamily:1006]);
        CHECK([other supportsFamily:1010]); // Other devices remain untouched.
        printf("PATCH regression PASS checks=%u\n", checks);
        return 0;
    }
}
