// SPDX-License-Identifier: AGPL-3.0-only
#pragma once
#include <cstring>
#include "../../native/portable/string_vibration.h"
#include "runtime/early.hpp"
#include "admission_cuts.hpp"

namespace experts::admission {
using anticipation::Mask;

// Raw device-rate PCM, including samples before the gate opened. A closed
// gate invalidates the voice evidence but need not erase that waveform.
// No access to the score or to future packets on either clock.
struct StringEntry {
    std::array<float,GG_VIBRATION_INPUT> samples{};
    int cursor=0;
    Mask count=0, last=0, clearAt=0, previous=0;

    void close() { last=clearAt=previous=0; }

    void reset() {
        close();
        count=cursor=0;
    }

    void push(const float* pcm,int n) {
        const int first=std::min(n,GG_VIBRATION_INPUT-cursor);
        std::memcpy(samples.data()+cursor,pcm,first*sizeof(float));
        if(n>first)std::memcpy(samples.data(),pcm+first,(n-first)*sizeof(float));
        cursor=(cursor+n)%GG_VIBRATION_INPUT;
        count+=n;
    }

    Mask finish(const anticipation::Early& forecaster, Mask end, unsigned rate, Mask base,
                Mask stock, const auto& spectrum) {
        if(last+512!=end)close();
        last=end;
        const double vibration=gg_vibration_logit(samples.data(),GG_VIBRATION_INPUT,cursor,count,rate);
        if(vibration>=gg_vibration_strong) clearAt=end;
        const bool tonal=clearAt && (end-clearAt)*1000<=80ULL*rate;
        const auto& clock=forecaster.clock;
        const auto start=clock.start && rate==48000 ? base+(clock.start-1)*160/147+1 : clock.start;
        const bool active=start && start<=end && clock.age>=0 && clock.age<5;
        const auto& frame=forecaster.history[forecaster.index];
        Mask accepted=tonal?stock:0;
        for(int m=0;m<51;++m) {
            const auto& row=frame[m];
            const float q=row[7];
            const Mask bit=Mask{1}<<(m+3);
            if(!active || (q<.025f && row[1]<.12f && row[3]<.35f))continue;
            const bool supported=row[1]>.35f || row[3]>.5f || row[8]>.5f;
            const bool disputed=(stock&bit) && !(previous&bit) && q<.5f && !supported;
            const bool distinct=!(stock&bit) && q>=.05f &&
                (m==0 || frame[m-1][7]<.15f) && (m==50 || frame[m+1][7]<.15f);
            if(tonal && !(disputed || distinct))continue;
            if(!tonal && (q<=.5f || vibration<gg_vibration_event || !(stock&bit || distinct)))continue;
            const auto x=forecaster.features(m,start,end,rate,spectrum[m+3]);
            const double pluck=anticipation::early_pluck.predict(x)[0];
            const double teacher=anticipation::early_teacher.predict(x)[0];
            if(!tonal && (pluck<pluck_clear || teacher<teacher_clear))continue;
            if(disputed && pluck<pluck_weak && teacher<teacher_weak) accepted&=~bit;
            else if((stock&bit) || (distinct && pluck>=pluck_rescue && (teacher>=teacher_rescue || supported)))
                accepted|=bit;
        }
        // A weak first observation may ask for confirmation once. Do not
        // repeatedly penalise a held string for the absence of a new pluck.
        previous=stock;
        return accepted;
    }
};
}
