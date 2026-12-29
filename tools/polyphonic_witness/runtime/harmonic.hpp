#pragma once
#if defined(__APPLE__) && !defined(GG_PORTABLE_FIT)
#include <Accelerate/Accelerate.h>
#define GG_ACCELERATE_FIT 1
#else
#include "dsp/RealFFT.h"
#define GG_ACCELERATE_FIT 0
#endif
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <iterator>

// 44.1 kHz residual model. Prepare once, outside the callback.
namespace experts {
class HarmonicFit {
    static constexpr int bins=384, length=4096, span=2048, voices=108;
    using Spectrum=std::array<float,bins>;
    using Coeff=std::array<float,voices>;
    std::array<float,8192> ring{};
    unsigned cursor=0;
#if GG_ACCELERATE_FIT
    FFTSetup setup=vDSP_create_fftsetup(12,kFFTRadix2);
#else
    guitarfx::RealFFT fft{length};
    std::array<std::complex<float>,span> packed{};
#endif
    std::array<float,length> real{};
#if GG_ACCELERATE_FIT
    std::array<float,length> imag{};
#endif
    std::array<float,span> window{};
    Spectrum before{},after{},fresh{},error{};
    Coeff z{};
    float maximum=0;

    void spectrum(Spectrum& dst,unsigned lag,const float* taper,int width) {
        for(int i=0;i<width;++i)
            real[i]=taper[i]*ring[(cursor-lag-width+i)%ring.size()];
        std::fill(real.begin()+width,real.end(),0);
#if GG_ACCELERATE_FIT
        imag.fill(0);
        DSPSplitComplex split{real.data(),imag.data()};
        vDSP_fft_zip(setup,&split,1,12,FFT_FORWARD);
        for(int i=0;i<bins;++i)
            dst[i]=std::sqrt(real[i+1]*real[i+1]+imag[i+1]*imag[i+1]);
#else
        fft.Forward(packed.data(),real.data(),real.data()+span);
        for(int i=0;i<bins;++i) dst[i]=std::sqrt(std::norm(packed[i+1]));
#endif
    }
    static float sumProducts(const float* a,const float* b,int n) {
        float sums[4]{};
        for(int j=0;j<n;j+=4)
            for(int k=0;k<4;++k) sums[k]+=a[j+k]*b[j+k];
        return (sums[0]+sums[1])+(sums[2]+sums[3]);
    }
    static float dot(const float* a,const Spectrum& b) {
#if GG_ACCELERATE_FIT
        return cblas_sdot(bins,a,1,b.data(),1);
#else
        return sumProducts(a,b.data(),bins);
#endif
    }
    // The trained Gaussian atoms have long, exactly zero tails in float32.
    // Keep whole reduction blocks to preserve SIMD lane alignment on both paths.
    struct AtomRange { std::uint16_t first,count; };
    inline static const auto ranges=[] {
        constexpr int block=64;
        static_assert(bins%block==0);
        std::array<AtomRange,std::size(atoms)/bins> spans{};
        for (std::size_t i=0;i<spans.size();++i) {
            const float* row=atoms+i*bins;
            int begin=0,end=bins;
            while(begin<end && row[begin]==0) ++begin;
            while(end>begin && row[end-1]==0) --end;
            begin=begin/block*block;
            end=(end+block-1)/block*block;
            spans[i]={std::uint16_t(begin),std::uint16_t(end-begin)};
        }
        return spans;
    }();
    static float atomDot(int i,const Spectrum& spectrum) {
        const auto [first,count]=ranges[i];
        if (!count) return 0;
        const float* row=atoms+i*bins+first;
        const float* band=spectrum.data()+first;
#if GG_ACCELERATE_FIT
        // Accelerate can change its reduction order for unaligned, shorter
        // vectors. Retain the original full dot product in that case.
        if ((reinterpret_cast<std::uintptr_t>(row) | reinterpret_cast<std::uintptr_t>(band)) & 15u)
            return dot(atoms+i*bins,spectrum);
        return cblas_sdot(count,row,1,band,1);
#else
        return sumProducts(row,band,count);
#endif
    }
public:
    HarmonicFit() {
        for(int i=0;i<span;++i) window[i]=.5-.5*std::cos(2*std::acos(-1.)*i/(span-1));
    }
#if GG_ACCELERATE_FIT
    bool valid() const {return setup!=nullptr;}
    ~HarmonicFit() { if(setup) vDSP_destroy_fftsetup(setup); }
#else
    bool valid() const {return true;}
#endif
    HarmonicFit(const HarmonicFit&)=delete;
    HarmonicFit& operator=(const HarmonicFit&)=delete;
    void reset() { ring.fill(0); cursor=0; }
    void push(const float* x,int n) {
        for(int i=0;i<n;++i) ring[cursor++%ring.size()]=x[i];
    }
    void fit(int a,int hop) {
        spectrum(after,0,window.data(),span);
        spectrum(before,(a+3)*hop,window.data(),span);
        float norm=std::max(std::sqrt(dot(after.data(),after)),1e-5f);
        for(int i=0;i<bins;++i) {
            fresh[i]=std::max(0.f,after[i]-before[i])/norm;
            before[i]/=norm;
            after[i]/=norm;
        }
        solve(16,.018f);
    }
    // The continuous head fits all energy, including held pitches. Use a
    // separate object so this fit never replaces the onset residual.
    template<class Sink>
    void current(const std::array<float,1024>& shortWindow, Sink sink) {
        spectrum(fresh,0,window.data(),span);
        spectrum(before,0,shortWindow.data(),1024);
        float norm=std::max(std::sqrt(dot(fresh.data(),fresh)),1e-5f);
        float shortNorm=std::max(std::sqrt(dot(before.data(),before)),1e-5f);
        for(int i=0;i<bins;++i) {
            fresh[i]/=norm;
            before[i]/=shortNorm;
        }
        solve(12,.012f);
        for(int m=3;m<54;++m) {
            const float a=z[m], b=z[m+54];
            const float gain=a*(a+2*dot(bank+m*bins,error))
                            +b*(b+2*dot(bank+(m+54)*bins,error))
                            +2*a*b*gram[m*voices+m+54];
            std::array<float,19> values{a,b,gain,shortNorm/norm};
            int col=4;
            for(auto input:{&fresh,&error,&before})
                for(int j=0;j<5;++j) values[col++]=atomDot(m*8+j,*input);
            sink(m,values);
        }
    }
private:
    void solve(int rounds,float penalty) {
        Coeff projection{},product{};
#if GG_ACCELERATE_FIT
        cblas_sgemv(CblasRowMajor,CblasNoTrans,voices,bins,1,bank,bins,fresh.data(),1,0,projection.data(),1);
#else
        for(int i=0;i<voices;++i) projection[i]=dot(bank+i*bins,fresh);
#endif
        z.fill(0);
        for(int k=0;k<rounds;++k) {
#if GG_ACCELERATE_FIT
            cblas_sgemv(CblasRowMajor,CblasNoTrans,voices,voices,1,gram,voices,z.data(),1,0,product.data(),1);
#else
            for(int i=0;i<voices;++i) product[i]=sumProducts(gram+i*voices,z.data(),voices);
#endif
            for(int i=0;i<voices;++i) z[i]=std::max(0.f,z[i]+stepSize*(projection[i]-product[i]-penalty));
        }
        error=fresh;
#if GG_ACCELERATE_FIT
        cblas_sgemv(CblasRowMajor,CblasTrans,voices,bins,-1,bank,bins,z.data(),1,1,error.data(),1);
#else
        for(int i=0;i<voices;++i) if(z[i]>0)
            for(int j=0;j<bins;++j) error[j]-=bank[i*bins+j]*z[i];
#endif
        maximum=0;
        for(int m=0;m<54;++m) maximum=std::max(maximum,weight(m));
    }
public:
    float weight(int m) const {return z[m]+z[m+54];}
    void append(int m,Vector& x) const {
        x[66]=weight(m);
        x[67]=dot(bank+m*bins,error)+z[m]+z[m+54]*gram[m*voices+m+54];
        x[68]=z[m];
        x[69]=z[m+54];
        x[70]=weight(m)/(maximum+1e-5f);
        int k=71;
        for(auto spectrum:{&fresh,&error,&after,&before})
            for(int j=0;j<8;++j) x[k++]=atomDot(m*8+j,*spectrum);
    }
};
}
