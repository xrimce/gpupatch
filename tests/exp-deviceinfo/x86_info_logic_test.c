#define AP7_X86_LOGIC_ONLY 1
#include "apple7fix-x86.m"
#include <stdio.h>

static unsigned checks;
#define CHECK(expr) do { ++checks; if (!(expr)) { \
    fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#expr); return 1; } } while (0)

int main(void) {
    for (int f=1001;f<=1009;f++) CHECK(ap7_x86_mask_supports(63,f));
    const int absent[]={1000,1010,1011,1012,1999,2002,3001,5001,5002,5003};
    for(unsigned i=0;i<sizeof(absent)/sizeof(absent[0]);i++) CHECK(!ap7_x86_mask_supports(63,absent[i]));
    for(int f=1001;f<=1011;f++) CHECK(!ap7_x86_mask_supports(0,f));
    CHECK(!ap7_x86_mask_supports(0,5001));
    for(unsigned bit=0;bit<8;bit++) {
        for(int f=1005;f<=1011;f++) {
            int expectedBit=f<=1009?f-1005:f-1004;
            CHECK(ap7_x86_mask_supports(1u<<bit,f)==(bit==(unsigned)expectedBit));
        }
        for(int f=1001;f<=1004;f++) CHECK(ap7_x86_mask_supports(1u<<bit,f)==(bit==0));
        CHECK(!ap7_x86_mask_supports(1u<<bit,5001));
    }
    CHECK(ap7_x86_values_valid(7,1009,63,1,1,1));
    CHECK(ap7_x86_values_valid(7,1005,1,1,1,1));
    CHECK(!ap7_x86_values_valid(6,1009,63,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1009,63,0,1,1));
    CHECK(!ap7_x86_values_valid(7,1009,63,1,0,1));
    CHECK(!ap7_x86_values_valid(7,1009,63,1,1,0));
    CHECK(!ap7_x86_values_valid(7,1004,63,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1012,63,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1009,0,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1009,0x1003f,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1010,63,1,1,1));
    CHECK(!ap7_x86_values_valid(7,1011,63,1,1,1));
    CHECK(ap7_x86_layout_digest("")==UINT64_C(14695981039346656037));
    CHECK(ap7_x86_layout_digest("a")==UINT64_C(0xaf63dc4c8601ec8c));
    printf("X86 INFO logic PASS checks=%u\n",checks);return 0;
}
