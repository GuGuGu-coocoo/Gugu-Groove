// Compatibility header. The unchanged game reads probabilities at
// its original feature boundaries. Attacks are visible only on publication.
#pragma once
#include "port.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <memory>
#include <vector>
namespace guitarfx {
namespace poly_note_model {
struct FrozenN24 {};
inline FrozenN24 Model(){return {};}
}
class PolyNoteDetector {
    n24port::State* stream=nullptr;
    n24port::View view{};
    alignas(32) float block[128]{};
    int fill=0,elapsed=0,hop=0;
    std::uint64_t frames=0;
    static bool known(int n){return n>=38&&n<=88;}
public:
    enum : int {kLowestNote=35,kNotes=54,kHighestNote=88};
    struct Event {
        enum class Type {Start,Stop};
        Type type;
        int note,sampleOffset;
    };
    PolyNoteDetector()=default;
    PolyNoteDetector(const PolyNoteDetector&)=delete;
    PolyNoteDetector& operator=(const PolyNoteDetector&)=delete;
    ~PolyNoteDetector(){n24port::destroy(stream);}
    void Prepare(double sr,poly_note_model::FrozenN24){
        if(sr!=44100 && sr!=48000)std::abort();
        n24port::destroy(stream);
        stream=n24port::create(int(sr));
        hop=sr==44100?236:256;
        Reset();
    }
    void SetThresholdDb(double t){if(t!=-50)std::abort();}
    void SetLowestNote(int n){if(n!=38)std::abort();}
    void SetFollowPitch(bool){} // No cents head in the frozen model.
    void Reset(){
        frames=0;fill=0;elapsed=0;
        view={};
        if(stream)n24port::reset(stream);
    }
    int HopSamples()const{return hop;}
    std::uint64_t FrameCount()const{return frames;}
    float StartProbability(int n)const{return known(n)?view.attack[n-38]:0.f;}
    float SoundingProbability(int n)const{return known(n)?view.ring[n-38]:0.f;}
    bool IsSounding(int n)const{return known(n)&&view.sounding[n-38];}
    double Pitch(int n)const{return n;}

    template<typename Emit> void Process(const float* x,int count,Emit emit){
        for(int i=0;i<count;++i){
            if(++elapsed==hop){elapsed=0;++frames;}
            block[fill++]=x[i];
            if(fill!=128)continue;
            fill=0;
            int n=n24port::push(stream,block,view);
            for(int j=0;j<n;++j){
                const auto& e=view.events[j];
                emit(Event{e.on?Event::Type::Start:Event::Type::Stop,e.midi,i});
            }
        }
    }
};
}
