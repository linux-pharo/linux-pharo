// SPDX-License-Identifier: GPL-2.0-only
/*
 * What the WebAssembly reference needs from a compiler runtime library that
 * is not installed for wasm32: the 128-bit multiplication that the backend
 * calls for a 64-bit multiplication with an overflow check. It is linked into
 * the reference only. The translator does that check itself.
 */

typedef unsigned long long u64;
typedef unsigned __int128 u128;

u128 __multi3(u128 a, u128 b)
{
	u64 a_low = (u64)a, a_high = (u64)(a >> 64);
	u64 b_low = (u64)b, b_high = (u64)(b >> 64);
	u64 a0 = (unsigned int)a_low, a1 = a_low >> 32;
	u64 b0 = (unsigned int)b_low, b1 = b_low >> 32;
	u64 p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
	u64 middle = (p00 >> 32) + (unsigned int)p01 + (unsigned int)p10;
	u64 low = (middle << 32) | (unsigned int)p00;
	u64 high = p11 + (p01 >> 32) + (p10 >> 32) + (middle >> 32)
		 + a_low * b_high + a_high * b_low;

	return ((u128)high << 64) | low;
}
