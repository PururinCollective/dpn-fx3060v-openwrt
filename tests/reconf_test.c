// SPDX-License-Identifier: GPL-2.0-only

/*
 * NijikaWrt PPPoE Half-Bridge on the host: MD5 and HMAC-MD5 of
 * package/nijika/src/nbreconf.c against the vectors of RFC 1321 and RFC
 * 2202, the key file (mode 600, kept over a restart), the replay counter and
 * the Authentication option of Reconfigure (tests/run.sh halfbridge).
 *
 *     cc -Ipackage/nijika/src -o reconf_test tests/reconf_test.c package/nijika/src/nbreconf.c
 *     reconf_test <key file>
 */
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "nbreconf.h"

static int pass, fail;

#define CHECK(what, cond) do { \
	if (cond) { pass++; printf("ok    %s\n", what); } \
	else { fail++; printf("FAIL  %s\n", what); } \
} while (0)

static const char *hex(const uint8_t *d, int n)
{
	static char b[80];
	int i;

	for (i = 0; i < n; i++)
		sprintf(b + 2 * i, "%02x", d[i]);
	return b;
}

static int md5_is(const char *msg, size_t len, const char *want)
{
	uint8_t h[16];

	nb_md5((const uint8_t *)msg, len, h);
	return !strcmp(hex(h, 16), want);
}

static int hmac_is(const uint8_t *k, size_t kl, const uint8_t *m, size_t ml, const char *want)
{
	uint8_t h[16];

	nb_hmac_md5(k, kl, m, ml, h);
	return !strcmp(hex(h, 16), want);
}

int main(int argc, char **argv)
{
	uint8_t k[80], m[80], auth[RECONF_AUTH_LEN], msg[64], key1[16], h[16];
	char big[1000];
	const uint8_t *a, *b;
	struct stat st;
	uint64_t r1, r2, rd;
	int i;

	if (argc < 2)
		return 2;
	unlink(argv[1]);

	/* RFC 1321 A.5 */
	CHECK("MD5 of the empty string", md5_is("", 0, "d41d8cd98f00b204e9800998ecf8427e"));
	CHECK("MD5 of abc", md5_is("abc", 3, "900150983cd24fb0d6963f7d28e17f72"));
	CHECK("MD5 of the alphabet", md5_is("abcdefghijklmnopqrstuvwxyz", 26, "c3fcd3d76192e4007dfb496cca67e13b"));
	CHECK("MD5 of 80 digits (two blocks)", md5_is("12345678901234567890123456789012345678901234567890123456789012345678901234567890",
						     80, "57edf4a22be3c955ac49da2e2107b67a"));
	memset(big, 'a', sizeof(big));
	CHECK("MD5 of 1000 bytes", md5_is(big, sizeof(big), "cabe45dcc9ae5b66ba86600cca6b8ba8"));
	CHECK("MD5 of 56 bytes (padding in a second block)", md5_is(big, 56, "3b0c8ac703f828b04c6c197006d17218"));

	/* RFC 2202 section 2 */
	memset(k, 0x0b, 16);
	CHECK("HMAC-MD5 test case 1", hmac_is(k, 16, (const uint8_t *)"Hi There", 8, "9294727a3638bb1c13f48ef8158bfc9d"));
	CHECK("HMAC-MD5 test case 2", hmac_is((const uint8_t *)"Jefe", 4, (const uint8_t *)"what do ya want for nothing?", 28,
					      "750c783e6ab0b503eaa86e310a5db738"));
	memset(k, 0xaa, 16);
	memset(m, 0xdd, 50);
	CHECK("HMAC-MD5 test case 3", hmac_is(k, 16, m, 50, "56be34521d144c88dbb8c733f0e8b3f6"));
	memset(k, 0xaa, 80);
	CHECK("HMAC-MD5 test case 6 (a key longer than a block)",
	      hmac_is(k, 80, (const uint8_t *)"Test Using Larger Than Block-Size Key - Hash Key First", 54,
		      "6b1ab7fe4bd7bf8f0b62e6ce61b9d0cd"));

	/* keys */
	CHECK("no key file: no error", reconf_load(argv[1]) == 0);
	CHECK("no key yet", reconf_key("02:00:00:00:00:01") == NULL);
	a = reconf_key_make("02:00:00:00:00:01");
	b = reconf_key_make("0003000102000000000a");
	CHECK("a key for each client", a && b && memcmp(a, b, 16));
	memcpy(key1, a, 16);
	CHECK("the same key again", reconf_key_make("02:00:00:00:00:01") == a && !memcmp(a, key1, 16));
	r1 = reconf_replay();
	r2 = reconf_replay();
	CHECK("replay counter from the clock, growing", r2 == r1 + 1 && r1 >= (uint64_t)time(NULL) << 20);
	reconf_save();
	CHECK("key file mode 600", !stat(argv[1], &st) && (st.st_mode & 0777) == 0600);
	CHECK("dropped once", reconf_key_drop("0003000102000000000a") == 1 && reconf_key_drop("0003000102000000000a") == 0 &&
	      reconf_key("0003000102000000000a") == NULL);
	reconf_save();

	/* the Authentication option: protocol 3, HMAC-MD5, RDM 0, counter, type */
	reconf_auth(auth, RECONF_AUTH_KEY, key1);
	for (rd = 0, i = 0; i < 8; i++)
		rd = rd << 8 | auth[3 + i];
	CHECK("auth: protocol 3, HMAC-MD5, monotonic counter, the key",
	      auth[0] == 3 && auth[1] == 1 && auth[2] == 0 && rd == r2 + 1 && auth[11] == 1 && !memcmp(auth + 12, key1, 16));
	reconf_auth(auth, RECONF_AUTH_HMAC, NULL);
	CHECK("auth: room for the HMAC", auth[11] == 2 && !memcmp(auth + 12, "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0", 16));
	memset(msg, 0x5a, sizeof(msg));
	memcpy(msg + 20, auth, RECONF_AUTH_LEN);
	reconf_sign(msg, sizeof(msg), 20 + RECONF_HMAC_AT, key1);
	memcpy(m, msg, sizeof(msg));
	memset(m + 20 + RECONF_HMAC_AT, 0, 16);
	nb_hmac_md5(key1, 16, m, sizeof(msg), h);
	CHECK("signed: the HMAC-MD5 of the message with that field zero", !memcmp(msg + 20 + RECONF_HMAC_AT, h, 16));

	/* a restart: the keys and the counter come back */
	rd = reconf_replay();
	reconf_save();
	reconf_key_drop("02:00:00:00:00:01");
	CHECK("a restart keeps the key", reconf_load(argv[1]) == 0 && (a = reconf_key("02:00:00:00:00:01")) && !memcmp(a, key1, 16));
	CHECK("a restart keeps the counter growing", reconf_replay() > rd);
	CHECK("an id too long for the table gets no key", ({ char l[300]; memset(l, 'a', 299); l[299] = 0; reconf_key_make(l) == NULL; }));

	printf("%d passed, %d failed\n", pass, fail);
	return fail != 0;
}
