/* Signed linear interpolation. Tables follow the immutable network in memory.
 * Out-of-domain values always go through the original library functions. */
enum { GG48_A = 256*256+1, GG48_T = 12*512+1 };
static inline float gg48_lookup(const float *tab,float x,float s) {
    const float u=fabsf(x)*s;
    const int i=(int)u;
    return copysignf(tab[i]+(u-i)*(tab[i+1]-tab[i]),x);
}
static inline float gg48_asinh(const float *tab,float x) {
    return fabsf(x)<256.f ? gg48_lookup(tab,x,256.f) : asinhf(x);
}
static inline float gg48_tanh(const float *tab,float x) {
    return fabsf(x)<12.f ? gg48_lookup(tab+GG48_A,x,512.f) : tanhf(x);
}
