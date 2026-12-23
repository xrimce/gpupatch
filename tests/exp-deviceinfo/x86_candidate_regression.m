// Same isolated regression coverage as tests/patch_regression.m, candidate copy.
#define AP7_TESTING 1
#include "apple7fix-x86.m"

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

int main(void) {
    @autoreleasepool {
        (void)apple7fix_init;
        unsetenv("AP7_X86_INFO_HOST");
#if defined(__x86_64__)
        CHECK(!x86_info_opted_in());
        const char *off[] = {"", "0", "true", "10", "1x"};
        for (unsigned i=0;i<sizeof(off)/sizeof(off[0]);i++) {
            setenv("AP7_X86_INFO_HOST",off[i],1);
            CHECK(!x86_info_opted_in());
        }
        setenv("AP7_X86_INFO_HOST","1",1);
        CHECK(x86_info_opted_in());
        ptrdiff_t ignored=0;
        CHECK(!x86_info_layout([TestBase class],&ignored));
        CHECK(!install_on_class([TestOtherDevice class]));
        CHECK(!has_own_method([TestOtherDevice class],@selector(supportsFamily:)));
#endif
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
        CHECK(!install_on_class([TestBase class]));
        CHECK(!install_on_class([TestBadABI class]));
        CHECK(!has_own_method([TestBadABI class], @selector(supportsFamily:)));
        setenv("AP7_MAX_FAMILY", "1009", 1);
        setenv("AP7_FAMILYNAME", "1", 1);
        IMP nameBefore = class_getMethodImplementation([TestBase class], @selector(familyName));
        SEL arraySel = @selector(supportsFamily:withFamilyArray:count:);
        IMP arrayBefore = class_getMethodImplementation([TestParavirt class], arraySel);
        CHECK(install_on_class([TestParavirt class]));
        CHECK(!install_on_class([TestParavirt class]));
        CHECK(class_getMethodImplementation([TestBase class], @selector(familyName)) == nameBefore);
        CHECK(class_getMethodImplementation([TestParavirt class], arraySel) == arrayBefore);
        TestParavirt *d = [TestParavirt new];
        TestOtherDevice *other = [TestOtherDevice new];
        CHECK([other.familyName isEqualToString:@"original"]);
        CHECK([d.familyName isEqualToString:@"Apple7"]);
        CHECK([d supportsFamily:1007]);
        CHECK(![d supportsFamily:1008]);
        CHECK(![d supportsFamily:1010]);
        CHECK(![d supportsFamily:1012]);
        CHECK(![d supportsFamily:2002]);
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
        CHECK([other supportsFamily:1010]);
        printf("PATCH candidate regression PASS checks=%u\n", checks);
        return 0;
    }
}
