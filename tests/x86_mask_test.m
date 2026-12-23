// Pure helper tests: no Foundation, Metal, driver loading or GPU submission.
// Default: clang -Wall -Wextra -Werror tests/x86_mask_test.m -o <test>
// Before integration, override the include relative to this file:
//   -DAP7_X86_TEST_SOURCE='"exp-deviceinfo/apple7fix-x86.m"'
#define AP7_X86_LOGIC_ONLY 1
#ifndef AP7_X86_TEST_SOURCE
#define AP7_X86_TEST_SOURCE "../apple7fix.m"
#endif
#include AP7_X86_TEST_SOURCE
#include <stdio.h>

static unsigned checks;
static unsigned failures;
static unsigned groups;

#define CHECK(expr) do { \
    ++checks; \
    if (!(expr)) { \
        ++failures; \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #expr); \
    } \
} while (0)

static void group_result(const char *name, unsigned before) {
    ++groups;
    printf("%s %s\n", failures == before ? "PASS" : "FAIL", name);
}

int main(void) {
    unsigned before = failures;
    for (int64_t f = 1001; f <= 1009; ++f)
        CHECK(ap7_x86_mask_supports(63, f));
    const int64_t absent[] = {1000, 1010, 1011, 1012, 1999, 2002, 3001, 5001, 5002, 5003, INT64_MIN, INT64_MAX};
    for (unsigned i = 0; i < sizeof(absent) / sizeof(absent[0]); ++i)
        CHECK(!ap7_x86_mask_supports(63, absent[i]));
    group_result("observed-mask-63", before);

    before = failures;
    for (int64_t f = 1000; f <= 6000; ++f) {
        CHECK(!ap7_x86_mask_supports(0, f));
        CHECK(ap7_x86_mask_supports(1, f) == (f >= 1001 && f <= 1005));
    }
    group_result("zero-mask-and-apple5-backward-families", before);

    before = failures;
    for (int64_t f = 1001; f <= 1012; ++f)
        CHECK(!ap7_x86_mask_supports(32, f));
    CHECK(!ap7_x86_mask_supports(32, 5001));
    group_result("apple9b-is-not-apple9-or-apple10", before);

    before = failures;
    CHECK(ap7_x86_mask_supports(64, 1010));
    CHECK(!ap7_x86_mask_supports(64, 1011));
    CHECK(!ap7_x86_mask_supports(128, 1010));
    CHECK(ap7_x86_mask_supports(128, 1011));
    CHECK(ap7_x86_values_valid(7, 1010, 64, 1, 1, 1));
    CHECK(ap7_x86_values_valid(7, 1011, 128, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1009, 63 | 256, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1009, 256, 1, 1, 1));
    group_result("apple10-11-and-unknown-bit-rejection", before);

    before = failures;
    for (unsigned bit = 0; bit < 8; ++bit) {
        for (int64_t f = 1001; f <= 1011; ++f) {
            unsigned expected = f <= 1005 ? 0 : f <= 1009 ? (unsigned)(f - 1005) : (unsigned)(f - 1004);
            CHECK(ap7_x86_mask_supports(1u << bit, f) == (bit == expected));
        }
        CHECK(!ap7_x86_mask_supports(1u << bit, 5001));
        CHECK(!ap7_x86_mask_supports(1u << bit, 5002));
    }
    group_result("each-mask-bit-and-metal-denial", before);

    before = failures;
    CHECK(ap7_x86_values_valid(7, 1009, 63, 1, 1, 1));
    CHECK(ap7_x86_values_valid(7, 1005, 1, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(0, 1009, 63, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(6, 1009, 63, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(8, 1009, 63, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1004, 63, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1012, 63, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1009, 1, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1009, 32, 1, 1, 1));
    CHECK(!ap7_x86_values_valid(7, 1009, 0, 1, 1, 1));
    group_result("flags-clamped-family-and-mask-validation", before);

    before = failures;
    for (unsigned markers = 0; markers < 8; ++markers)
        CHECK(ap7_x86_values_valid(7, 1009, 63, markers & 1, markers & 2, markers & 4) == (markers == 7));
    group_result("all-defined-marker-combinations", before);

    before = failures;
    const char encoding[] = "{DeviceInfo=II}";
    const char changed[] = "{DeviceInfo=IQ}";
    CHECK(encoding[0] != '\0');
    CHECK(ap7_x86_layout_digest(encoding) == ap7_x86_layout_digest(encoding));
    CHECK(ap7_x86_layout_digest(encoding) != ap7_x86_layout_digest(changed));
    CHECK(ap7_x86_layout_digest(encoding) != ap7_x86_layout_digest(""));
    // Empty input has a defined digest (the FNV-1a offset basis), NOT a
    // valid layout. Production requires a non-empty exact-length encoding.
    CHECK(ap7_x86_layout_digest("") == UINT64_C(14695981039346656037));
    CHECK(ap7_x86_layout_digest("a") == UINT64_C(0xaf63dc4c8601ec8c));
    group_result("layout-fingerprint-not-layout-validation", before);

    printf("X86 MASK %s groups=%u checks=%u failures=%u\n",
           failures ? "FAIL" : "PASS", groups, checks, failures);
    return failures ? 1 : 0;
}
