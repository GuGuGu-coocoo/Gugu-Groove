// History, impact classification and pre-award contradiction.
#pragma once
#include "strings.hpp"
#include <complex>
namespace live {
using C=std::complex<float>;
struct History {
    using Row=float[P][12];
    Row rows[17];
    int pos;
    Row& advance(){
        pos=(pos+1)%17;
        auto& y=rows[pos];
        for(int m=0;m<P;++m){
            std::fill_n(y[m],9,0.f);
            std::copy_n(at(1)[m]+9,3,y[m]+9);
        }
        return y;
    }
    const Row& at(int lag) const {return rows[(pos+17-lag)%17];}
    float prob(int m) const {return m<0||m>=P?0:at(0)[m][0];}
};
struct Spectrum {
    C tw[4096];
    unsigned rev[4096];
    C radix[3][4096];
    float power[2049],taper[3][3072],impact_window[2][3072];
    struct Bin {int at;float part;};
    struct Target {Bin bin[3][8][3];int other[12];unsigned match[8];} tones[P]{};
    Spectrum(int sr) {
        for(int i=0;i<4096;++i){
            tw[i]=std::polar(1.f,float(-2*pi*i/4096));
            rev[i]=i?(rev[i>>1]>>1)|((i&1)*2048):0;
        }
        for(int j=0;j<3;++j){
            int n=768<<j;
            float *w=taper[j];
            for(int i=0;i<n;++i)w[i]=.5-.5*std::cos(2*pi*i/(n-1));
            float norm=std::sqrt(norm2(w,n));
            for(int i=0;i<n;++i)w[i]/=norm;
        }
        for(int j=0;j<2;++j){
            int n=j?3072:1024;
            for(int i=0;i<n;++i){
                int k=std::min(i,n-1-i);
                impact_window[j][i]=k>=128?1:.5-.5*std::cos(2*pi*k/255);
            }
        }
        constexpr int offsets[]={-24,-19,-12,-7,-2,-1,1,2,7,12,19,24};
        for(int m=0;m<P;++m){
            auto& t=tones[m];
            for(int h=0;h<8;++h){
                double freq=hz(m)*(h+1);
                for(int j=0;j<12;++j){
                    int r=t.other[j]=m+offsets[j];
                    if(r<0||r>=P) continue;
                    double k=std::nearbyint(freq/hz(r));
                    if(k>=1&&k<=8&&std::abs(freq-k*hz(r))<std::max(5.,freq*.009))t.match[h]|=1u<<j;
                }
                for(int scale=0;scale<3;++scale)for(int j=0;j<3;++j){
                    double f=std::clamp(4096*(freq/sr+(j==0?0.:j==1?-1.6:1.6)/(768<<scale)),0.,2047.);
                    t.bin[scale][h][j]={int(f),float(f-int(f))};
                }
            }
        }
    }
    C third[1024];
    void prepare_third(){
        for(int i=0;i<1024;++i) third[i]=std::polar(1.f,float(-2*pi*i/3072));
    }
    // 3072 = 3 x 1024. The three sub-transforms are interleaved by sample.
    void transform(const float *signal,int n,int filled){
        int stride=n==3072?3:1,bins=n/stride,shift=bins==4096?0:bins==2048?1:2;
        for(int k=0;k<stride;++k){
            C* a=radix[k];
            for(int j=0;j<bins;++j) a[rev[j]>>shift]=j*stride+k<filled?signal[j*stride+k]:0.f;
            for(int b=1;b<bins;b*=2) for(int z=0;z<bins;z+=2*b) for(int j=0;j<b;++j){
                C x=a[z+j],y=a[z+j+b]*tw[j*(2048/b)];
                a[z+j]=x+y; a[z+j+b]=x-y;
            }
        }
        if(stride==1){
            for(int i=0;i<=n/2;++i)power[i]=std::norm(radix[0][i]);
        } else for(int i=0;i<=1536;++i){
            int j=i%1024;
            C r=third[j]*(i<1024?C(1,0):C(-.5f,-.866025404f));
            power[i]=std::norm(radix[0][j]+r*(radix[1][j]+r*radix[2][j]));
        }
    }
    bool impact(const float *end,int sr){
        using namespace weights;
        bool sound=false;
        for(int i=-512;i<0;++i) sound|=std::abs(end[i])>1.e-6f;
        if(!sound)return false;
        constexpr int edges[]={0,60,115,180,260,400,630,900,1300,1800,2600,3800,5400,8000,12000,20000};
        const float *x=end-3072;
        float f[115],total=1.e-14f;
        for(int j=0;j<24;++j)total+=(f[j]=norm2(x+128*j,128)/128);
        for(int j=0;j<24;++j)f[j]=std::log1p(100*f[j]/total);
        for(int j=1;j<24;++j){
            float rise=0;
            for(int k=128*j;k<128*(j+1);++k)rise+=sq(x[k]-x[k-1]);
            f[23+j]=std::log1p(100*rise/(128*total));
        }
        for(int j=0;j<2;++j){
            int n=j?3072:1024;
            float w[3072],*y=f+47+34*j;
            for(int i=0;i<n;++i)w[i]=end[i-n]*impact_window[j][i];
            transform(w,n,n);
            float full=1.e-14f;
            for(int b=0;b<16;++b){
                int lo=(edges[b]*n+sr-1)/sr,hi=b==15?n/2+1:(edges[b+1]*n+sr-1)/sr;
                float sum=0,peak=0;
                for(int k=lo;k<hi;++k){sum+=power[k];peak=std::max(peak,power[k]);}
                full+=sum;y[b]=sum;y[16+b]=peak;
            }
            for(int b=0;b<16;++b){
                y[16+b]/=y[b]+full*1.e-5f;
                y[b]=std::log1p(10000*y[b]/full);
            }
            float norm=std::max(norm2(w,n),1.e-14f);
            y[32]=std::log1p(50*sq(*std::max_element(w,w+n))/norm);
            y[33]=std::log1p(50*sq(*std::min_element(w,w+n))/norm);
        }
        for(int i=0;i<115;++i)f[i]=(f[i]-impact_mean[i])/impact_scale[i];
        float a[64],b[24];
        dense<64>(f,115,impact_w0,impact_b0,a);
        for(auto& v:a)v=std::max(v,0.f);
        dense<24>(a,64,impact_w1,impact_b1,b);
        float logit=impact_b2[0];
        for(int i=0;i<24;++i)logit+=std::max(0.f,b[i])*impact_w2[i];
        return logit>=0;
    }
    uint64_t veto(const float *end,const History& h){
        using namespace weights;
        float all[P][205];
        int pitch[P],count=0;
        for(int m=0;m<P;++m){
            bool seen=false;
            for(auto& z:h.rows)seen|=z[m][0]>=.5f||z[m][9]>=.5f||z[m][3]>0||z[m][4]>0;
            if(!seen)continue;
            float *f=all[count];pitch[count++]=m;
            int out=0;
            for(int lag:{0,2,5,9}){
                std::copy_n(h.at(lag)[m],12,f+out);out+=12;
            }
            for(int j=0;j<12;++j){
                float hi=-1.e12f,a=0,b=0;
                for(int i=0;i<17;++i){
                    float v=h.at(i)[m][j];hi=std::max(v,hi);
                    if(i<4)a+=v;
                    if(i>=9)b+=v;
                }
                f[48+j]=hi;f[60+j]=a/4;f[72+j]=b/8;
            }
            out=84;
            for(int j:{0,1,3,4,9}){
                float sum=0,low=1.e12f,var=0;
                for(auto& row:h.rows){float v=row[m][j];sum+=v;low=std::min(low,v);}
                for(auto& row:h.rows)var+=sq(row[m][j]-sum/17);
                f[out++]=h.at(0)[m][j]-h.at(16)[m][j];
                f[out++]=h.at(0)[m][j]-h.at(3)[m][j];
                f[out++]=std::sqrt(var/17); f[out++]=low;
            }
            for(int j=0;j<12;++j){
                int r=tones[m].other[j];
                f[104+j]=(r>=0&&r<P)?std::max(h.at(0)[r][0],h.at(0)[r][9]):0;
            }
            for(int i=0;i<8;++i){
                float peak=0;
                for(int j=0;j<12;++j)if(tones[m].match[i]&(1u<<j))peak=std::max(peak,f[104+j]);
                f[116+i]=peak;
            }
        }
        if(!count)return 0;
        for(int scale=0;scale<3;++scale){
            int n=768<<scale;
            float w[3072];
            for(int j=0;j<n;++j)w[j]=end[j-n]*taper[scale][j];
            float floor=norm2(w,n)+1.e-10f;
            transform(w,4096,n);
            for(int k=0;k<count;++k){
                float *f=all[k]+124+scale*27;
                f[24]=f[26]=0;f[25]=-1.e12f;
                for(int j=0;j<8;++j){
                    float v[3];
                    for(int q=0;q<3;++q){
                        Bin b=tones[pitch[k]].bin[scale][j][q];
                        v[q]=power[b.at]*(1-b.part)+power[b.at+1]*b.part;
                    }
                    float s=(v[1]+v[2])*.5f;
                    f[j]=std::log1p(v[0]/floor);
                    f[j+8]=(v[0]-s)/(v[0]+s+floor);
                    f[j+16]=f[j]*(1-all[k][116+j]);
                    f[24]+=f[j+16];if(j)f[25]=std::max(f[25],f[j+16]);f[26]+=f[j+8]/8;
                }
            }
        }
        uint64_t denied=0;
        for(int k=0;k<count;++k){
            float *f=all[k],a[64],b[32];
            for(int j=0;j<205;++j)f[j]=std::clamp((f[j]-veto_mean[j])*veto_scale[j],-6.f,6.f);
            dense<64>(f,205,veto_w0,veto_b0,a);
            for(auto& v:a)v=std::max(v,0.f);
            dense<32>(a,64,veto_w1,veto_b1,b);
            float v=veto_b2[0];
            for(int j=0;j<32;++j)v+=std::max(0.f,b[j])*veto_w2[j];
            if(v>cuts[0])denied|=uint64_t(1)<<pitch[k];
        }
        return denied;
    }
};
}
