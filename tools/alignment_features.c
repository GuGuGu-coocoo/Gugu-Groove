/* Offline alignment features only; not part of live guitar recognition. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#define RATE 11025
#define PI 3.14159265358979323846

static void spectrum(const float *input, int size, double *magnitude) {
    double re[4096], im[4096];
    for (int i=0; i<size; i++) { re[i]=input[i]*(.5-.5*cos(2*PI*i/(size-1))); im[i]=0; }
    for (int i=1,j=0;i<size;i++) {
        int bit=size>>1; for (;j&bit;bit>>=1) j^=bit; j^=bit;
        if(i<j) { double t=re[i];re[i]=re[j];re[j]=t; }
    }
    for(int len=2;len<=size;len<<=1) {
        double ar=cos(-2*PI/len),ai=sin(-2*PI/len);
        for(int i=0;i<size;i+=len) {
            double wr=1,wi=0;
            for(int j=0;j<len/2;j++) {
                int a=i+j,b=a+len/2;
                double vr=re[b]*wr-im[b]*wi,vi=re[b]*wi+im[b]*wr;
                re[b]=re[a]-vr;im[b]=im[a]-vi;re[a]+=vr;im[a]+=vi;
                double next=wr*ar-wi*ai;wi=wr*ai+wi*ar;wr=next;
            }
        }
    }
    for(int i=0;i<=size/2;i++) magnitude[i]=hypot(re[i],im[i]);
}

int main(void) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
#endif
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
    double mag[2049],contrast[2049];
    for(size_t frame=0;frame<frames;frame++) {
        spectrum(data+frame*1102,4096,mag);
        for(int i=0;i<=2048;i++) {double sum=0;int n=0;for(int j=i-5;j<=i+5;j++)if(j>=0&&j<=2048){sum+=mag[j];n++;}contrast[i]=fmax(0,mag[i]-sum/n);}
        double chroma[12]={0};
        for(int midi=28;midi<=88;midi++) {
            double frequency=440*pow(2,(midi-69)/12.0),salience=0;
            for(int harmonic=1;harmonic<=4;harmonic++) {
                int bin=(int)lround(frequency*harmonic*4096/RATE);double peak=0;
                for(int k=bin-1;k<=bin+1;k++)if(k>=0&&k<=2048)peak=fmax(peak,contrast[k]);
                salience+=peak/harmonic;
            }
            chroma[midi%12]+=salience;if(midi<53)bass[frame*12+midi%12]+=salience;
        }
        printf("%s[",frame?",":"");for(int pc=0;pc<12;pc++)printf("%s%.6g",pc?",":"",chroma[pc]);printf("]");
    }
    printf("],\"bass\":[");for(size_t frame=0;frame<frames;frame++){printf("%s[",frame?",":"");for(int pc=0;pc<12;pc++)printf("%s%.6g",pc?",":"",bass[frame*12+pc]);printf("]");}
    printf("],\"onset_start\":%.9f,\"onset_hop\":%.9f,\"flux\":[",256.0/RATE,110.0/RATE);
    double previous[257]={0},small[257];int first=1;
    for(size_t start=0;start+512<=count;start+=110) {
        spectrum(data+start,512,small);double flux=0;
        for(int i=1;i<=256;i++){double current=log1p(small[i]);flux+=fmax(0,current-previous[i]);previous[i]=current;}
        printf("%s%.6g",first?"":",",flux);first=0;
    }
    printf("]}\n");free(bass);free(data);return 0;
}
