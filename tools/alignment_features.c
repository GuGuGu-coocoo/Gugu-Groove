/* Offline alignment features only; not part of live guitar recognition. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#define RATE 11025
#define PI 3.14159265358979323846
#define CHROMA_COUNT 12

typedef struct { double chroma[CHROMA_COUNT], bass[CHROMA_COUNT]; } harmony_row;
typedef struct { double seconds; harmony_row harmony; } reference_point;

static double dot(const double *actual, const double *expected, int compensated) {
#if defined(__clang__)
#pragma clang fp contract(off)
#elif defined(_MSC_VER)
#pragma fp_contract(off)
#endif
    double total = 0.0, error = 0.0;
    for (int i = 0; i < CHROMA_COUNT; ++i) {
        double term = actual[i] * expected[i];
        double next = total + term;
        if (compensated)
            error += fabs(total) >= fabs(term) ? (total - next) + term : (term - next) + total;
        total = next;
    }
    return error != 0.0 && isfinite(error) ? total + error : total;
}

static int coarse_scores(void) {
#if defined(__clang__)
#pragma clang fp contract(off)
#elif defined(_MSC_VER)
#pragma fp_contract(off)
#endif
    uint32_t counts[3];
    double timing[3];
    if (fread(counts, sizeof(counts), 1, stdin) != 1 || fread(timing, sizeof(timing), 1, stdin) != 1) return 2;
    uint32_t points = counts[0], frames = counts[1];
    double start = timing[0], hop = timing[1], midpoint = timing[2];
    if (points == 0 || points > 32768 || frames == 0 || frames > 4096 || !(hop > 0.0)) return 2;
    reference_point *reference = malloc(points * sizeof(*reference));
    harmony_row *features = malloc(frames * sizeof(*features));
    if (!reference || !features || fread(reference, sizeof(*reference), points, stdin) != points ||
            fread(features, sizeof(*features), frames, stdin) != frames) {
        free(features);
        free(reference);
        return 2;
    }
    uint32_t first = 0;
    for (uint32_t i = 0; i < points; ++i) first += reference[i].seconds < midpoint;
    double required[3] = {fmax(24.0, 0.75 * points), fmax(24.0, 0.75 * first),
        fmax(24.0, 0.75 * (points - first))};
    for (int step = -300; step <= 300; ++step) {
        double offset = step / 10.0, sums[3] = {0};
        uint32_t valid[3] = {0};
        for (uint32_t i = 0; i < points; ++i) {
            const reference_point *point = &reference[i];
            double index = nearbyint((point->seconds + offset - start) / hop);
            if (!(index >= 0.0 && index < frames)) continue;
            const harmony_row *actual = &features[(uint32_t)index];
            double value = dot(actual->chroma, point->harmony.chroma, counts[2])
                         + 0.4 * dot(actual->bass, point->harmony.bass, counts[2]);
            int segment = point->seconds < midpoint ? 1 : 2;
            sums[0] += value;
            sums[segment] += value;
            ++valid[0];
            ++valid[segment];
        }
        for (int i = 0; i < 3; ++i) sums[i] = valid[i] >= required[i] ? sums[i] / valid[i] : -100.0;
        if (fwrite(sums, sizeof(sums), 1, stdout) != 1) break;
    }
    free(features);
    free(reference);
    return ferror(stdout) ? 3 : 0;
}

typedef struct {
    double window[4096], twiddle_real[4096], twiddle_imag[4096];
    int reversed[4096];
} spectrum_plan;

static void plan_spectrum(spectrum_plan *plan, int size) {
    plan->reversed[0] = 0;
    for (int i = 1, j = 0; i < size; ++i) {
        int bit = size >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        plan->reversed[i] = j;
    }
    for (int i = 0; i < size; ++i) plan->window[i] = .5 - .5 * cos(2 * PI * i / (size - 1));
    for (int length = 2; length <= size; length <<= 1) {
        double ar = cos(-2 * PI / length), ai = sin(-2 * PI / length);
        double wr = 1, wi = 0;
        for (int k = 0, half = length / 2; k < half; ++k) {
            plan->twiddle_real[half + k] = wr;
            plan->twiddle_imag[half + k] = wi;
            double next = wr * ar - wi * ai;
            wi = wr * ai + wi * ar;
            wr = next;
        }
    }
}

static void spectrum(const spectrum_plan *plan, const float *input, int size, double *magnitude) {
    double re[4096], im[4096];
    for (int i = 0; i < size; ++i) {
        int source = plan->reversed[i];
        re[i] = input[source] * plan->window[source];
        im[i] = 0;
    }
    for(int len=2;len<=size;len<<=1) {
        int half = len / 2;
        for(int i=0;i<size;i+=len) {
            for(int j=0;j<half;j++) {
                double wr = plan->twiddle_real[half + j], wi = plan->twiddle_imag[half + j];
                int a=i+j,b=a+half;
                double vr=re[b]*wr-im[b]*wi,vi=re[b]*wi+im[b]*wr;
                re[b]=re[a]-vr;im[b]=im[a]-vi;re[a]+=vr;im[a]+=vi;
            }
        }
    }
    for(int i=0;i<=size/2;i++) magnitude[i]=hypot(re[i],im[i]);
}

int main(int argc, char **argv) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
#endif
    if (argc == 2 && strcmp(argv[1], "--coarse") == 0) {
#ifdef _WIN32
        _setmode(_fileno(stdout), _O_BINARY);
#endif
        return coarse_scores();
    }
    size_t capacity=RATE*4,count=0;float *data=malloc(capacity*sizeof(float));
    if(!data)return 2;
    while(!feof(stdin)) {
        if(count==capacity) { capacity*=2;float *next=realloc(data,capacity*sizeof(float));if(!next){free(data);return 2;}data=next; }
        size_t n=fread(data+count,sizeof(float),capacity-count,stdin);count+=n;
        if(!n&&ferror(stdin)){free(data);return 3;}
    }
    if(count<4096){free(data);return 4;}
    for(size_t i=0;i<count;i++)if(!isfinite(data[i])){free(data);return 5;}
    printf("{\"duration_seconds\":%.9f,\"harmony_start\":%.9f,\"harmony_hop\":%.9f,\"chroma\":[",(double)count/RATE,2048.0/RATE,1102.0/RATE);
    size_t frames=(count-4096)/1102+1;
    double *bass=calloc(frames*12,sizeof(double));if(!bass){free(data);return 2;}
    spectrum_plan plan;
    plan_spectrum(&plan, 4096);
    int bins[61][4];
    for (int midi = 28; midi <= 88; ++midi) {
        double frequency = 440 * pow(2, (midi - 69) / 12.0);
        for (int harmonic = 1; harmonic <= 4; ++harmonic)
            bins[midi - 28][harmonic - 1] = (int)lround(frequency * harmonic * 4096 / RATE);
    }
    double mag[2049],contrast[2049];
    for(size_t frame=0;frame<frames;frame++) {
        spectrum(&plan,data+frame*1102,4096,mag);
        for(int i=0;i<=2048;i++) {double sum=0;int n=0;for(int j=i-5;j<=i+5;j++)if(j>=0&&j<=2048){sum+=mag[j];n++;}contrast[i]=fmax(0,mag[i]-sum/n);}
        double chroma[12]={0};
        for(int midi=28;midi<=88;midi++) {
            double salience=0;
            for(int harmonic=1;harmonic<=4;harmonic++) {
                int bin=bins[midi-28][harmonic-1];double peak=0;
                for(int k=bin-1;k<=bin+1;k++)if(k>=0&&k<=2048)peak=fmax(peak,contrast[k]);
                salience+=peak/harmonic;
            }
            chroma[midi%12]+=salience;if(midi<53)bass[frame*12+midi%12]+=salience;
        }
        printf("%s[",frame?",":"");for(int pc=0;pc<12;pc++)printf("%s%.6g",pc?",":"",chroma[pc]);printf("]");
    }
    printf("],\"bass\":[");for(size_t frame=0;frame<frames;frame++){printf("%s[",frame?",":"");for(int pc=0;pc<12;pc++)printf("%s%.6g",pc?",":"",bass[frame*12+pc]);printf("]");}
    printf("],\"onset_start\":%.9f,\"onset_hop\":%.9f,\"flux\":[",256.0/RATE,110.0/RATE);
    plan_spectrum(&plan, 512);
    double previous[257]={0},small[257];int first=1;
    for(size_t start=0;start+512<=count;start+=110) {
        spectrum(&plan,data+start,512,small);double flux=0;
        for(int i=1;i<=256;i++){double current=log1p(small[i]);flux+=fmax(0,current-previous[i]);previous[i]=current;}
        printf("%s%.6g",first?"":",",flux);first=0;
    }
    printf("]}\n");free(bass);free(data);return 0;
}
