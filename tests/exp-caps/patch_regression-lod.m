// Isolated class-local LOD regression; production constructor is not invoked.
#define AP7_TESTING 1
#include "apple7fix-lod.m"

static unsigned checks;
#define CHECK(expr) do { ++checks; if (!(expr)) { \
    fprintf(stderr,"FAIL line=%d expression=%s\n",__LINE__,#expr); return 1; \
} } while (0)

@interface LODBase : NSObject
- (BOOL)supportsQueryTextureLOD;
- (BOOL)supportsFamily:(NSInteger)family;
@end
@implementation LODBase
- (BOOL)supportsQueryTextureLOD { return NO; }
- (BOOL)supportsFamily:(NSInteger)family { return family>=1001 && family<=1005; }
@end
@interface LODInherited : LODBase
- (BOOL)hostSupportsFamily:(NSInteger)family;
@end
@implementation LODInherited
- (BOOL)hostSupportsFamily:(NSInteger)family { return (family>=1001 && family<=1009) || family==5001; }
@end
@interface LODOwned : LODInherited @end
@implementation LODOwned
- (BOOL)supportsQueryTextureLOD { return NO; }
@end
@interface LODSibling : LODBase @end
@implementation LODSibling @end
@interface LODMissingHost : LODBase @end
@implementation LODMissingHost @end
@interface LODBadABI : NSObject
- (NSInteger)supportsQueryTextureLOD;
@end
@implementation LODBadABI
- (NSInteger)supportsQueryTextureLOD { return 0; }
@end
@interface LODMissingMethod : NSObject @end
@implementation LODMissingMethod @end

int main(int argc, const char **argv) {
    @autoreleasepool {
        (void)apple7fix_init;
        if (argc!=2) return 2;
        Class target=Nil;
        BOOL missingHost=NO;
        if (!strcmp(argv[1],"inherited")) target=[LODInherited class];
        else if (!strcmp(argv[1],"owned")) target=[LODOwned class];
        else if (!strcmp(argv[1],"missing-host")) { target=[LODMissingHost class]; missingHost=YES; }
        else return 2;
        unsetenv("AP7_LOD"); unsetenv("AP7_FAMILYNAME");
        setenv("AP7_MAX_FAMILY","1009",1); setenv("AP7_METAL3","1",1);
        SEL lod=sel_registerName("supportsQueryTextureLOD");
        SEL fam=sel_registerName("supportsFamily:");
        Class parent=class_getSuperclass(target);
        IMP baseBefore=class_getMethodImplementation([LODBase class],lod);
        IMP parentBefore=class_getMethodImplementation(parent,lod);
        IMP siblingBefore=class_getMethodImplementation([LODSibling class],lod);
        IMP targetBefore=class_getMethodImplementation(target,lod);
        IMP familyBefore=class_getMethodImplementation(target,fam);
        LODBase *d=[target new];
        CHECK(!d.supportsQueryTextureLOD);
        CHECK(!install_lod_on_class(target));
        CHECK(class_getMethodImplementation(target,lod)==targetBefore);
        const char *disabled[]={"0","","true","1garbage","01","11","yes"};
        for (unsigned i=0;i<sizeof(disabled)/sizeof(*disabled);++i) {
            setenv("AP7_LOD",disabled[i],1);
            CHECK(!install_lod_on_class(target));
            CHECK(!d.supportsQueryTextureLOD);
        }
        setenv("AP7_LOD","1",1);
        CHECK(!install_lod_on_class(Nil));
        CHECK(!install_lod_on_class([LODMissingMethod class]));
        CHECK(!class_getInstanceMethod([LODMissingMethod class],lod));
        IMP badBefore=class_getMethodImplementation([LODBadABI class],lod);
        CHECK(!install_lod_on_class([LODBadABI class]));
        CHECK(class_getMethodImplementation([LODBadABI class],lod)==badBefore);
        CHECK(!atomic_load_explicit(&lod_installed,memory_order_acquire));
        setenv("AP7_LOD","0",1);
        CHECK(install_on_class(target)==!missingHost);
        CHECK(!d.supportsQueryTextureLOD);
        setenv("AP7_LOD","1",1);
        // Must work even after family installation, or without its host predicate.
        CHECK(install_on_class(target));
        CHECK(d.supportsQueryTextureLOD);
        CHECK(has_own_method(target,lod));
        CHECK(class_getMethodImplementation([LODBase class],lod)==baseBefore);
        CHECK(class_getMethodImplementation(parent,lod)==parentBefore);
        CHECK(class_getMethodImplementation([LODSibling class],lod)==siblingBefore);
        CHECK(![LODBase new].supportsQueryTextureLOD);
        CHECK(![LODSibling new].supportsQueryTextureLOD);
        IMP after=class_getMethodImplementation(target,lod);
        CHECK(!install_on_class(target));
        CHECK(class_getMethodImplementation(target,lod)==after);
        CHECK([d supportsFamily:1009]==!missingHost);
        CHECK([d supportsFamily:5001]==!missingHost);
        if (missingHost) {
            CHECK(class_getMethodImplementation(target,fam)==familyBefore);
            CHECK(!atomic_load_explicit(&installed,memory_order_acquire));
        }
        const char *type=method_getTypeEncoding(class_getInstanceMethod(target,lod));
        char expected[32]; snprintf(expected,sizeof(expected),"%s16@0:8",@encode(BOOL));
        CHECK(!strcmp(type,expected));
        printf("LOD regression PASS mode=%s checks=%u ABI=%s familyInstalled=%d\n",
               argv[1],checks,type,atomic_load_explicit(&installed,memory_order_acquire));
        return 0;
    }
}
