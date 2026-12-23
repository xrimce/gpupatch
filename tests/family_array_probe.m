#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdio.h>

// Compare the private helper against its inherited, unmodified implementation.
int main(void) {
    @autoreleasepool {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice();
        if (!d) return 99;
        SEL sel = sel_registerName("supportsFamily:withFamilyArray:count:");
        Method inherited = class_getInstanceMethod(class_getSuperclass(object_getClass(d)), sel);
        if (!inherited || ![d respondsToSelector:sel]) return 77;
        typedef BOOL (*Query)(id, SEL, NSInteger, const NSInteger *, NSUInteger);
        Query original = (Query)method_getImplementation(inherited);
        Query current = (Query)(void *)objc_msgSend;
        NSInteger arrays[][3] = {{1005}, {1007}, {1009, 1010}, {1009, 1005}, {2002}, {5001}};
        NSUInteger counts[] = {1, 1, 2, 2, 1, 1};
        NSInteger families[] = {0, 1005, 1007, 1009, 1010, 2002, 5001};
        int mismatches = 0;
        for (unsigned f = 0; f < sizeof(families)/sizeof(*families); ++f) {
            for (unsigned a = 0; a < sizeof(counts)/sizeof(*counts); ++a) {
                BOOL expected = original(d, sel, families[f], arrays[a], counts[a]);
                BOOL actual = current(d, sel, families[f], arrays[a], counts[a]);
                BOOL member = NO;
                for (NSUInteger i = 0; i < counts[a]; ++i)
                    if (arrays[a][i] == families[f]) member = YES;
                printf("family=%ld array=%ld,%ld count=%lu inherited=%d current=%d\n",
                       (long)families[f], (long)arrays[a][0], (long)arrays[a][1],
                       (unsigned long)counts[a], expected, actual);
                mismatches += expected != actual || actual != member;
            }
        }
        printf("ARRAY mismatches=%d\n", mismatches);
        return mismatches ? 1 : 0;
    }
}
