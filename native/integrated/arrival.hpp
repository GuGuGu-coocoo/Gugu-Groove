// Paired entry and per-pitch innovation, on observed input only.
#pragma once
#include "evidence.hpp"
namespace live {
inline float dot(const float* a,const float* b,int n) {
    float s=0;
    for(int i=0;i<n;++i)s+=a[i]*b[i];
    return s;
}
inline void affine(const float* x,int n,const float* w,const float* b,float* out,int k,bool tanh=false) {
    for(int i=0;i<k;++i){
        float v=dot(x,w+n*i,n)+b[i];
        out[i]=tanh?std::tanh(v):v;
    }
}
inline void whiten(float* x,int n,const float *mean,const float *inv){
    for(int j=0;j<n;++j)x[j]=std::clamp((x[j]-mean[j])*inv[j],-5.f,5.f);
}
struct Onset {
    C micro[P][128][8],rotation[P][32][8];
    float short_w[4],long_w[12];
    static void window(float *w,int n){
        for(int i=0;i<n;++i) w[i]=(1-std::cos(2*pi*(i+.5)/n))/n;
    }
    explicit Onset(int rate){
        window(short_w,4);window(long_w,12);
        for(int m=0;m<P;++m)for(int j=0;j<8;++j){
            double a=-2*pi*hz(m)*(j+1)/rate;
            for(int k=0;k<128;++k)micro[m][k][j]=C(std::cos(a*k),std::sin(a*k))/128.f;
            for(int k=0;k<32;++k)rotation[m][k][j]=C(std::cos(a*128*k),std::sin(a*128*k));
        }
    }
    static void summary(float a[20][28],int col,int n,float *z){
        std::fill_n(z,6*n,0.f);
        for(int j=0;j<n;++j) {
            z[4*n+j]=a[19][col+j];
            z[5*n+j]=a[0][col+j];
            for(int i=0;i<20;++i){
                float x=a[i][col+j];
                z[(i<8?0:i<13?1:i<17?2:3)*n+j]+=x/(i<8?8:i<13?5:i<17?4:3);
                z[5*n+j]=std::max(z[5*n+j],x);
            }
        }
    }
    void embed(const float* x,int m,const History& history,float *out) const {
        using namespace weights;
        C partial[32][8]={},prev[8]={};
        float energy[32],bright[32],curves[20][28];
        for(int i=0;i<32;++i){
            const float *p=x+i*128;
            energy[i]=norm2(p,128)/128;
            float high=0;
            for(int k=1;k<128;++k)high+=sq(p[k]-p[k-1]);
            bright[i]=std::sqrt(high/127);
            for(int k=0;k<128;++k)for(int j=0;j<8;++j)partial[i][j]+=micro[m][k][j]*p[k];
            for(int j=0;j<8;++j)partial[i][j]*=rotation[m][i][j];
            if(i<11)continue;
            float norm=std::sqrt(dot(energy+i-11,long_w,12))+1.e-6f;
            for(int j=0;j<8;++j){
                C a{},b{};
                for(int t=0;t<4;++t)a+=partial[i-3+t][j]*short_w[t];
                for(int t=0;t<12;++t)b+=partial[i-11+t][j]*long_w[t];
                if(i>=12){
                    auto *v=curves[i-12];
                    v[j]=std::log1p(16*std::abs(a)/norm);
                    v[8+j]=std::log1p(16*std::abs(b)/norm);
                    v[16+j]=std::log1p(16*std::abs(a-prev[j])/norm);
                }
                prev[j]=a;
            }
            if(i>=12){
                auto *v=curves[i-12];
                float e=std::sqrt(energy[i]);
                v[24]=std::log1p(e/norm);v[25]=std::log1p(bright[i]/norm);
                v[26]=std::asinh(std::log((e+1.e-6f)/(std::sqrt(energy[i-1])+1.e-6f)));
                v[27]=std::asinh(std::log((bright[i]+1.e-6f)/(bright[i-1]+1.e-6f)));
            }
        }
        float harmonic[144],wide[24],z[84]={};
        summary(curves,0,24,harmonic);
        summary(curves,24,4,wide);
        whiten(harmonic,144,age_harmonic_mean,age_harmonic_inv);
        whiten(wide,24,age_wide_mean,age_wide_inv);
        affine(harmonic,144,age_tones_weight,age_tones_bias,z,16,true);
        affine(z,16,age_presence_weight,age_presence_bias,z+16,1);
        affine(wide,24,age_action_weight,age_action_bias,z+17,6,true);
        affine(z+17,6,age_motion_weight,age_motion_bias,z+23,1);
        for(int i=0;i<8;++i)for(int j=0;j<12;++j){
            float v=history.at(7-i)[m][j];
            if(j>=3&&j<8)v=std::tanh(v/4);
            int k=i==0?0:i==3?1:i==6?2:i==7?3:-1;
            if(k>=0)z[24+k*12+j]=v;
            z[72+j]+=v/8;
        }
        whiten(z+24,60,age_prior_mean,age_prior_inv);
        affine(z,84,age_joint_weight,age_joint_bias,out+6,16,true);
        affine(out+6,16,age_age_weight,age_age_bias,out,6);
    }
    void pairs(const float* end,const History& history,IntegratedFrame& frame) const {
        using namespace weights;
        int top[6]={-1,-1,-1,-1,-1,-1};
        for(int m=0;m<P;++m){
            int v=m;
            for(int& j:top) if(history.prob(v)>history.prob(j))std::swap(j,v);
        }
        float high[6]={},emb[6][22];bool cached[6]={};
        for(int j=0;j<6&&top[j]>=0;++j)
            for(int i=0;i<16;++i)high[j]=std::max(high[j],history.at(i)[top[j]][1]);
        for(int a=0;a<5&&history.prob(top[a])>=.5f;++a)
            for(int b=a+1;b<6&&history.prob(top[b])>=.16f;++b){
                if(std::max(high[a],high[b])<.25f)continue;
                for(int i:{a,b}) if(!cached[i]){
                    embed(end-4096,top[i],history,emb[i]);cached[i]=true;
                }
                float joint[44];
                for(int j=0;j<22;++j){
                    joint[j]=.5f*(emb[a][j]+emb[b][j]);
                    joint[j+22]=std::abs(emb[a][j]-emb[b][j]);
                }
                if(dot(joint,age_both_weight,44)+age_both_bias[0]>cuts[1])
                    frame.pairs[frame.pair_count++]=(38+std::min(top[a],top[b]))*128+38+std::max(top[a],top[b]);
            }
    }
};

// Regularised projection onto the fourteen sinusoid columns. Build once per rate.
struct Forecast {
    struct Basis {float left[14][704],mid[14][704],fit[14][512],test[14][128],raw[14][512];int bins[7];};
    Basis b[P];
    float unique[P][P][7];
    template<int n> static void filters(double d[14][2048],int offset,float (&out)[14][n]){
        double a[14][28]={};
        for(int i=0;i<14;++i){
            a[i][14+i]=1;
            for(int j=0;j<=i;++j){
                double x=i==j?.074*n:0;
                for(int k=0;k<n;++k)x+=d[i][offset+k]*d[j][offset+k];
                a[i][j]=a[j][i]=x;
            }
        }
        for(int i=0;i<14;++i){
            double p=a[i][i];
            for(double& v:a[i])v/=p;
            for(int j=0;j<14;++j)if(j!=i){
                double u=a[j][i];
                for(int k=0;k<28;++k)a[j][k]-=u*a[i][k];
            }
        }
        for(int i=0;i<14;++i)for(int k=0;k<n;++k){
            double x=0;
            for(int j=0;j<14;++j)x+=a[i][14+j]*d[j][k+offset];
            out[i][k]=x;
        }
    }
    explicit Forecast(int sr){
        for(int m=0;m<P;++m){
            double wave[14][2048];
            for(int j=0;j<7;++j){
                double f=hz(m)*(j+1);
                b[m].bins[j]=int(std::nearbyint(f*2048/sr));
                for(int k=0;k<2048;++k){
                    double a=f*(2*pi/sr)*(k-1920);
                    wave[j*2][k]=std::cos(a);wave[j*2+1][k]=std::sin(a);
                }
                for(int r=0;r<P;++r){
                    double gap=f;
                    for(int h=1;h<=7;++h)gap=std::min(gap,std::abs(f-h*hz(r)));
                    double a=pi*512*gap/sr;
                    unique[m][r][j]=a==0?0:1-std::pow(std::sin(a)/a,2);
                }
            }
            filters(wave,0,b[m].left);filters(wave,704,b[m].mid);filters(wave,1408,b[m].fit);
            for(int j=0;j<14;++j){
                std::copy_n(wave[j]+1408,512,b[m].raw[j]);
                std::copy_n(wave[j]+1920,128,b[m].test[j]);
            }
        }
    }
    void compete(const float *end,Spectrum& fft,float *scores) const {
        fft.transform(end-640,2048,512);
        for(int i=0;i<P;++i){
            float v=0;
            for(int k:b[i].bins)v+=std::pow(fft.power[k],.35f);
            scores[i]=v/7;
        }
    }
    bool proof(const float *end,int m,const float* scores)const{
        using namespace weights;
        int rival=m<2?m+2:0;
        for(int i=0;i<P;++i)if(std::abs(i-m)>1&&scores[i]>scores[rival])rival=i;
        auto& a=b[m];auto& r=b[rival];
        const float* x=end-2048;
        float past[14],old[14],bg[14],carry[14],other[14],current[14],delta[14],f[79];
        for(int i=0;i<14;++i){
            past[i]=dot(a.left[i],x,704);old[i]=dot(a.mid[i],x+704,704);
        }
        for(int j=0;j<7;++j){
            int k=2*j;
            float pa=norm2(past+k,2),pc=norm2(old+k,2),prod=dot(past+k,old+k,2);
            float angle=std::clamp(std::atan2(past[k]*old[k+1]-past[k+1]*old[k],prod),-.42f,.42f);
            float decay=std::clamp(std::sqrt(pc/(pa+1.e-12f)),.48f,1.f);
            float trust=2*std::max(0.f,prod)/(pa+pc+1.e-12f);
            auto extrapolate=[&](float dt,float *p){
                float u=std::cos(angle*dt),v=std::sin(angle*dt),scale=trust*std::pow(decay,dt);
                p[k]=(old[k]*u-old[k+1]*v)*scale;p[k+1]=(old[k+1]*u+old[k]*v)*scale;
            };
            extrapolate(608.f/704,bg);extrapolate(928.f/704,carry);
            f[j]=pc;f[7+j]=trust;f[14+j]=decay;f[42+j]=unique[m][rival][j];
        }
        // Factor the cross-projection through the shared 512-sample domain.
        float residual[512],independent[512];
        for(int i=0;i<512;++i){
            float v=x[1408+i];
            for(int k=0;k<14;++k)v-=bg[k]*a.raw[k][i];
            residual[i]=v;
        }
        for(int k=0;k<14;++k)other[k]=dot(r.fit[k],residual,512);
        for(int i=0;i<512;++i){
            float v=x[1408+i];for(int k=0;k<14;++k)v-=other[k]*r.raw[k][i];
            independent[i]=v;
        }
        for(int k=0;k<14;++k){
            current[k]=dot(a.fit[k],x+1408,512);
            delta[k]=(dot(a.fit[k],independent,512)-bg[k])*unique[m][rival][k/2];
        }
        float err[128],e0=0,e1=0,p0=0,p1=0;
        for(int i=0;i<128;++i){
            float base=0,change=0;
            for(int k=0;k<14;++k){
                base+=carry[k]*a.test[k][i]+other[k]*r.test[k][i];
                change+=delta[k]*a.test[k][i];
            }
            err[i]=x[1920+i]-base;
            e0+=sq(err[i]);e1+=sq(err[i]-change);p0+=sq(base);p1+=sq(change);
        }
        float u=norm2(end-128,128),scale=u+norm2(end-640,512)*.25f+1.e-12f;
        for(int j=0;j<7;++j){
            int k=2*j;
            float y=dot(a.test[k],err,128)/64,z=dot(a.test[k+1],err,128)/64;
            f[21+j]=norm2(current+k,2);f[28+j]=norm2(carry+k,2);f[35+j]=norm2(delta+k,2);
            f[49+j]=sq(y)+sq(z);
            f[56+j]=std::asinh((f[49+j]-sq(y-delta[k])-sq(z-delta[k+1]))*128/scale);
            for(int i:{0,21,28,35,49})f[i+j]=std::log1p(f[i+j]*128/scale);
        }
        auto margin=[&](float s){return (scores[m]-s)/(scores[m]+s+1.e-6f);};
        for(int j:{1,12})f[63+(j==12)]=margin(std::max(m>=j?scores[m-j]:0,m+j<P?scores[m+j]:0));
        f[65]=margin(scores[rival]);f[66]=(e0-e1)/(e0+e1+.04f*scale);
        f[67]=std::log1p(e0/scale);f[68]=std::log1p(e1/scale);
        f[69]=std::log1p(norm2(other,14)*128/scale);
        f[70]=std::log1p(p0/scale);f[71]=std::log1p(p1/scale);f[72]=u/scale;
        constexpr int range[]={0,6,11,13,14,15,16};
        for(int i=0;i<6;++i){
            int length=range[i+1]-range[i];
            f[i+73]=std::log1p(norm2(x+range[i]*128,length*128)/(length*scale));
        }
        float hidden[48];
        whiten(f,79,predict_mean,predict_inv);
        affine(f,79,predict_w0,predict_b0,hidden,48,true);
        return dot(hidden,predict_w1,48)+predict_b1[0]>cuts[2];
    }
};
}
