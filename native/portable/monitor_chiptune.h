#ifndef GG_MONITOR_CHIPTUNE_H
#define GG_MONITOR_CHIPTUNE_H

/* Audio-only, six-note guitar-to-chip resynthesis. Reuses the existing
 * read-only ProbeDSP harmonic-dictionary separator; it owns separate kernels,
 * windows and oscillators, never the game's analyzer/gate/onset state.
 *
 * create/prepare/destroy are control-side setup operations and may allocate.
 * process/reset allocate nothing. The containing chain owns mix/level/bypass.
 * Link the same DSP.c already used by the Mac and Windows input engines.
 */
#include "../Sources/ProbeCore.h"
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#define GG_CHIP_NOTES 49
#define GG_CHIP_VOICES 6
#define GG_CHIP_FAST 1024
#define GG_CHIP_SLOW 2048
#define GG_CHIP_PI 3.14159265358979323846

typedef struct {
    int midi;
    double frequency, amplitude;
} GGChiptuneVoice;

typedef struct {
    double phase, frequency, target_frequency, amplitude, target_amplitude;
} GGChipOscillator;

typedef struct GGChiptune {
    ProbeDSP *fast_dsp, *slow_dsp;
    double sample_rate, analysis_rate;
    double sample_phase, previous_sample;
    double high_x, high_y, low1, low2;
    double high_pole, low_step, attack_step, release_step, frequency_step;
    double input_power, power_step, analysis_rms;
    double output_low1, output_low2, output_step;
    int mono_note, mono_mode, mono_candidate;
    unsigned int mono_confirmations;
    double recent_tone[GG_CHIP_NOTES], reference_tone[GG_CHIP_NOTES];
    double held_amplitudes[GG_CHIP_NOTES];
    float history[GG_CHIP_SLOW], analysis[GG_CHIP_SLOW];
    unsigned int cursor, filled, fast_hop, slow_hop, fast_stride, slow_stride;
    double fast_amplitudes[GG_CHIP_NOTES], slow_amplitudes[GG_CHIP_NOTES];
    double fast_frequencies[GG_CHIP_NOTES], slow_frequencies[GG_CHIP_NOTES];
    unsigned char fast_confirmations[GG_CHIP_NOTES], fast_misses[GG_CHIP_NOTES], slow_confirmations[GG_CHIP_NOTES];
    GGChipOscillator oscillators[GG_CHIP_NOTES];
    unsigned char active_oscillators[GG_CHIP_NOTES];
    int active_count;
    GGChiptuneVoice selected[GG_CHIP_VOICES];
    int selected_count;
    unsigned long long samples, fast_analyses, slow_analyses;
} GGChiptune;

static inline void gg_chiptune_reset(GGChiptune *s) {
    if (!s) return;
    s->sample_phase=s->previous_sample=s->high_x=s->high_y=s->low1=s->low2=0;
    s->input_power=s->analysis_rms=s->output_low1=s->output_low2=0;
    s->mono_note=s->mono_candidate=-1;s->mono_mode=s->mono_confirmations=0;
    s->cursor=s->filled=s->fast_hop=s->slow_hop=0;
    s->samples=s->fast_analyses=s->slow_analyses=0;
    s->selected_count=s->active_count=0;
    memset(s->history,0,sizeof(s->history));
    memset(s->analysis,0,sizeof(s->analysis));
    memset(s->fast_amplitudes,0,sizeof(s->fast_amplitudes));
    memset(s->slow_amplitudes,0,sizeof(s->slow_amplitudes));
    memset(s->fast_frequencies,0,sizeof(s->fast_frequencies));
    memset(s->slow_frequencies,0,sizeof(s->slow_frequencies));
    memset(s->fast_confirmations,0,sizeof(s->fast_confirmations));
    memset(s->fast_misses,0,sizeof(s->fast_misses));
    memset(s->slow_confirmations,0,sizeof(s->slow_confirmations));
    memset(s->recent_tone,0,sizeof(s->recent_tone));
    memset(s->reference_tone,0,sizeof(s->reference_tone));
    memset(s->held_amplitudes,0,sizeof(s->held_amplitudes));
    memset(s->oscillators,0,sizeof(s->oscillators));
    memset(s->selected,0,sizeof(s->selected));
}

static inline int gg_chiptune_prepare(GGChiptune *s,double rate) {
    if (!s || !isfinite(rate) || rate<8000 || rate>192000) return 0;
    if (!s->fast_dsp || !s->slow_dsp) return 0;
    s->sample_rate=rate;
    s->analysis_rate=fmin(24000,rate);
    s->fast_stride=(unsigned int)(s->analysis_rate*.008);
    s->slow_stride=(unsigned int)(s->analysis_rate*.016);
    /* Warm both template/Gram caches before a processing sample is accepted. */
    probe_poly_prepare(s->fast_dsp,s->analysis_rate);
    probe_poly_prepare(s->slow_dsp,s->analysis_rate);
    s->high_pole=exp(-2*GG_CHIP_PI*35/rate);
    s->low_step=1-exp(-2*GG_CHIP_PI*fmin(6000,s->analysis_rate*.3)/rate);
    s->attack_step=1-exp(-1/(.003*rate));
    s->release_step=1-exp(-1/(.012*rate));
    s->frequency_step=1-exp(-1/(.003*rate));
    s->power_step=1-exp(-1/(.002*rate));
    s->output_step=1-exp(-2*GG_CHIP_PI*fmin(4200,rate*.18)/rate);
    gg_chiptune_reset(s);
    return 1;
}

static inline void gg_chiptune_destroy(GGChiptune *s) {
    if (!s) return;
    probe_dsp_destroy(s->fast_dsp);probe_dsp_destroy(s->slow_dsp);free(s);
}

static inline GGChiptune *gg_chiptune_create(double rate) {
    GGChiptune *s=(GGChiptune *)calloc(1,sizeof(*s));
    if (!s) return NULL;
    s->fast_dsp=probe_dsp_create(GG_CHIP_FAST);
    s->slow_dsp=probe_dsp_create(GG_CHIP_SLOW);
    if (!gg_chiptune_prepare(s,rate)) {gg_chiptune_destroy(s);return NULL;}
    return s;
}

static inline void gg_chip_read_window(GGChiptune *s,unsigned int count) {
    const unsigned int start=(s->cursor+GG_CHIP_SLOW-count)%GG_CHIP_SLOW;
    const unsigned int tail=GG_CHIP_SLOW-start;
    const unsigned int first=count<tail?count:tail;
    memcpy(s->analysis,s->history+start,first*sizeof(*s->history));
    if (first<count) memcpy(s->analysis+first,s->history,(count-first)*sizeof(*s->history));
}

static inline void gg_chip_store_estimate(GGChiptune *s,ProbePoly *poly,int fast) {
    double *amplitudes=fast?s->fast_amplitudes:s->slow_amplitudes;
    double *frequencies=fast?s->fast_frequencies:s->slow_frequencies;
    memset(amplitudes,0,GG_CHIP_NOTES*sizeof(double));
    double maximum=0;
    unsigned char fast_seen[GG_CHIP_NOTES]={0};
    for (int i=0;i<poly->count;i++) maximum=fmax(maximum,poly->notes[i].amplitude);
    for (int i=0;i<poly->count;i++) {
        ProbePolyNote *note=&poly->notes[i];
        int index=note->midi-40;
        if (index<0 || index>=GG_CHIP_NOTES) continue;
        int lone_fundamental=poly->count==1 && note->harmonic_support==1 &&
            !(note->flags&PROBE_POLY_SHARED_HARMONICS);
        /* Conservative synth admission: an overtone should not become a loud
         * independent square oscillator. This does not change game detection. */
        if (note->confidence<(lone_fundamental?.57:(fast?.72:.65)) || note->amplitude<maximum*.16 ||
            note->amplitude<.0004 || !isfinite(note->frequency)) continue;
        /* Non-octave overtones (especially a lower string's third partial)
         * need appreciable independent amplitude before becoming a voice.
         * Octaves remain available for ordinary guitar chord voicings. */
        int weak_overtone=0;
        for (int lower=0;lower<poly->count;lower++) {
            ProbePolyNote *parent=&poly->notes[lower];
            if (parent->midi>=note->midi || parent->amplitude<maximum*.16) continue;
            double ratio=pow(2,(note->midi-parent->midi)/12.0);
            int harmonic=(int)lround(ratio);
            if (harmonic<3 || harmonic>8 || (harmonic&(harmonic-1))==0) continue;
            if (fabs(1200*log2(ratio/harmonic))<28 && note->amplitude<maximum*.32) weak_overtone=1;
        }
        if (weak_overtone) continue;
        amplitudes[index]=note->amplitude;
        frequencies[index]=note->frequency;
        if (fast) {
            fast_seen[index]=1;
            if (((lone_fundamental&&note->confidence>=.60) ||
                 (note->confidence>=.88&&note->harmonic_support>=3)) && note->amplitude>=maximum*.25) {
                if (s->fast_confirmations[index]<2) s->fast_confirmations[index]++;
            } else s->fast_confirmations[index]=0;
        }
    }
    if (fast) for (int i=0;i<GG_CHIP_NOTES;i++) {
        if (!fast_seen[i]) {
            s->fast_confirmations[i]=0;
            if (s->fast_misses[i]<8) s->fast_misses[i]++;
        } else s->fast_misses[i]=0;
    }
    if (!fast) for (int i=0;i<GG_CHIP_NOTES;i++) {
        if (amplitudes[i]>0) {if (s->slow_confirmations[i]<3) s->slow_confirmations[i]++;}
        else s->slow_confirmations[i]=0;
    }
    s->analysis_rms=pow(10,poly->rms_db/20);
}

static inline void gg_chip_select(GGChiptune *s) {
    s->selected_count=0;
    memset(s->selected,0,sizeof(s->selected));
    for (int note=0;note<GG_CHIP_NOTES;note++) {
        double slow=s->slow_amplitudes[note],fast=s->fast_amplitudes[note];
        double amplitude=slow,frequency=s->slow_frequencies[note];
        int was_active=s->oscillators[note].target_amplitude>0;
        /* The long view cannot keep an upper note alive indefinitely after
         * two short views have lost it. Low fundamentals need the long view's
         * resolution unless a separately periodic single note is certain. */
        int tone_missing=s->recent_tone[note]<fmax(.00025,s->reference_tone[note]*.28);
        if (!was_active && slow>0 && s->slow_confirmations[note]<2) amplitude=0;
        if (note+40>=52 && s->fast_misses[note]>=2 && tone_missing) amplitude=0;
        if (s->mono_mode && note!=s->mono_note && s->slow_confirmations[note]<2) amplitude=0;
        if (s->mono_mode && note!=s->mono_note && !fast && tone_missing) amplitude=0;
        if (fast>0 && (slow>0 || (note+40>=52 && s->fast_confirmations[note]>=2) ||
                       (s->mono_mode && note==s->mono_note))) {
            amplitude=fast;frequency=s->fast_frequencies[note];
        }
        /* One missed short frame holds the stable voice rather than toggling
         * it off/on. New uncertain voices still need repeated short evidence
         * or independent long-window support. */
        if (amplitude<=0 && was_active && note+40>=52 && s->fast_misses[note]<2 && !s->mono_mode) {
            amplitude=s->held_amplitudes[note];
            frequency=s->oscillators[note].target_frequency;
        }
        if (amplitude<=0) continue;
        int position=s->selected_count;
        if (position<GG_CHIP_VOICES) s->selected_count++;
        else if (amplitude<=s->selected[position-1].amplitude) continue;
        else position--;
        while (position>0 && s->selected[position-1].amplitude<amplitude) {
            if (position<GG_CHIP_VOICES) s->selected[position]=s->selected[position-1];
            position--;
        }
        s->selected[position]=(GGChiptuneVoice){note+40,frequency,amplitude};
    }
    /* Separator coefficients are relative voice evidence, not an output gain.
     * Allocate the measured input RMS across the admitted notes. This keeps
     * quiet plucks quiet instead of saturating a square-wave peak budget. */
    double energy=0;
    for (int i=0;i<s->selected_count;i++) energy+=s->selected[i].amplitude*s->selected[i].amplitude;
    double gain=.90*s->analysis_rms/sqrt(fmax(energy,1e-16));
    unsigned char selected[GG_CHIP_NOTES]={0};
    for (int i=0;i<s->selected_count;i++) selected[s->selected[i].midi-40]=1;
    for (int i=0;i<s->selected_count;i++) {
        GGChiptuneVoice *voice=&s->selected[i];
        int index=voice->midi-40;GGChipOscillator *osc=&s->oscillators[index];
        /* Across a neighbouring semitone, transfer the retiring oscillator's
         * phase/frequency. The measured target remains continuous for bends,
         * slides and vibrato; there is no equal-tempered pitch correction. */
        if (osc->target_amplitude==0) for (int delta=-2;delta<=2;delta++) {
            int old=index+delta;
            if (!delta || old<0 || old>=GG_CHIP_NOTES || selected[old]) continue;
            GGChipOscillator *previous=&s->oscillators[old];
            if (previous->target_amplitude<=0) continue;
            osc->phase=previous->phase;osc->frequency=previous->frequency;osc->amplitude=previous->amplitude;
            previous->amplitude=previous->target_amplitude=0;break;
        }
        if (osc->target_amplitude<=0) s->reference_tone[index]=s->recent_tone[index];
        else s->reference_tone[index]+=.20*(s->recent_tone[index]-s->reference_tone[index]);
        s->held_amplitudes[index]=voice->amplitude;
        voice->amplitude*=gain;
        osc->target_amplitude=voice->amplitude;
        double cents=osc->target_frequency>0?1200*log2(voice->frequency/osc->target_frequency):100;
        if (osc->target_frequency<=0) osc->target_frequency=voice->frequency;
        else if (fabs(cents)>6) osc->target_frequency*=pow(2,cents*(fabs(cents)>50?.65:.35)/1200);
        if (osc->frequency==0) osc->frequency=voice->frequency;
    }
    /* Update the render list on analysis hops. Keep released voices until
     * their envelope ends and the original MIDI order for the audio sum. */
    s->active_count=0;
    for (int i=0;i<GG_CHIP_NOTES;i++) {
        GGChipOscillator *osc=&s->oscillators[i];
        if (!selected[i]) {
            osc->target_amplitude=0;s->held_amplitudes[i]=0;
        }
        if (osc->target_amplitude>0 || osc->amplitude>0)
            s->active_oscillators[s->active_count++]=(unsigned char)i;
    }
}

static inline void gg_chip_analyze(GGChiptune *s,int fast) {
    unsigned int count=fast?GG_CHIP_FAST:GG_CHIP_SLOW;
    gg_chip_read_window(s,count);
    ProbePoly poly=probe_polyphonic(fast?s->fast_dsp:s->slow_dsp,s->analysis,s->analysis_rate,-65);
    ProbePitch pitch={0};
    if (fast) {
        pitch=probe_pitch(s->fast_dsp,s->analysis,s->analysis_rate,-65);
        int midi=pitch.frequency>0?(int)lround(69+12*log2(pitch.frequency/440.0)):0;
        double fundamental=pitch.frequency>0?probe_tone_amplitude(s->analysis,count,s->analysis_rate,pitch.frequency):0;
        int periodic=midi>=40&&midi<=88&&pitch.clarity>=.985&&fundamental>pow(10,pitch.rms_db/20)*.25;
        if (periodic) {
            if (s->mono_candidate==midi-40) s->mono_confirmations++;
            else {s->mono_candidate=midi-40;s->mono_confirmations=1;}
        } else {s->mono_candidate=-1;s->mono_confirmations=0;}
        int single=poly.count==1&&pitch.frequency>0&&fabs(1200*log2(pitch.frequency/poly.notes[0].frequency))<28;
        s->mono_mode=periodic&&(s->mono_confirmations>=2||single);
        s->mono_note=s->mono_mode?s->mono_candidate:-1;
        for (int i=0;i<GG_CHIP_NOTES;i++) if (s->slow_amplitudes[i]>0 || s->oscillators[i].target_amplitude>0) {
            double frequency=s->slow_frequencies[i]>0?s->slow_frequencies[i]:s->oscillators[i].target_frequency;
            s->recent_tone[i]=probe_tone_amplitude(s->analysis,count,s->analysis_rate,frequency);
        }
    }
    gg_chip_store_estimate(s,&poly,fast);
    if (fast && s->mono_mode) {
        double maximum=0;
        for (int i=0;i<GG_CHIP_NOTES;i++) maximum=fmax(maximum,s->fast_amplitudes[i]);
        s->fast_amplitudes[s->mono_note]=fmax(maximum,s->analysis_rms);
        s->fast_frequencies[s->mono_note]=pitch.frequency;
        s->fast_confirmations[s->mono_note]=2;s->fast_misses[s->mono_note]=0;
    }
    if (fast) s->fast_analyses++;else s->slow_analyses++;
    gg_chip_select(s);
}

static inline double gg_chip_blep(double phase,double step) {
    if (phase<step) {double x=phase/step;return 2*x-x*x-1;}
    if (phase>1-step) {double x=(phase-1)/step;return x*x+2*x+1;}
    return 0;
}

/* waveform0/1/2 and octave multiplier.5/1/2 may be smoothly interpolated by the
 * containing chain. This method returns wet-only sound without output gain. */
static inline double gg_chiptune_process(GGChiptune *s,double input,double waveform,double octave_multiplier) {
    if (!s) return 0;
    if (!isfinite(input)) input=0;
    s->samples++;
    s->input_power+=s->power_step*(input*input-s->input_power);
    double high=input-s->high_x+s->high_pole*s->high_y;
    s->high_x=input;s->high_y=high;
    s->low1+=s->low_step*(high-s->low1);
    s->low2+=s->low_step*(s->low1-s->low2);
    s->sample_phase+=s->analysis_rate;
    if (s->sample_phase>=s->sample_rate) {
        s->sample_phase-=s->sample_rate;
        double fraction=s->sample_phase/s->analysis_rate;
        s->history[s->cursor]=(float)(s->low2+(s->previous_sample-s->low2)*fraction);
        if (++s->cursor==GG_CHIP_SLOW) s->cursor=0;
        if (s->filled<GG_CHIP_SLOW) s->filled++;
        s->fast_hop++;s->slow_hop++;
        if (s->filled==GG_CHIP_FAST || (s->filled>=GG_CHIP_FAST && s->fast_hop>=s->fast_stride)) {
            s->fast_hop=0;gg_chip_analyze(s,1);
        }
        if (s->filled==GG_CHIP_SLOW && s->slow_analyses==0) {
            s->slow_hop=0;gg_chip_analyze(s,0);
        } else if (s->filled>=GG_CHIP_SLOW && s->slow_hop>=s->slow_stride) {
            s->slow_hop=0;gg_chip_analyze(s,0);
        }
    }
    s->previous_sample=s->low2;
    double sum=0,total_amplitude=0;
    const double shape_weights[]={fmax(0,1-fabs(waveform)),fmax(0,1-fabs(waveform-1)),fmax(0,1-fabs(waveform-2))};
    int retained=0;
    for (int voice=0;voice<s->active_count;voice++) {
        int note=s->active_oscillators[voice];
        GGChipOscillator *osc=&s->oscillators[note];
        double envelope_step=osc->target_amplitude>osc->amplitude?s->attack_step:s->release_step;
        osc->amplitude+=envelope_step*(osc->target_amplitude-osc->amplitude);
        if (osc->amplitude<1e-8 && osc->target_amplitude==0) {osc->amplitude=0;continue;}
        if (retained!=voice) s->active_oscillators[retained]=(unsigned char)note;
        retained++;
        osc->frequency+=s->frequency_step*(osc->target_frequency-osc->frequency);
        double step=fmin(.4,fmax(0,osc->frequency*octave_multiplier/s->sample_rate)),wave=0;
        if (step<=0) continue;
        for (int shape=0;shape<3;shape++) {
            double weight=shape_weights[shape];
            if (weight<1e-8) continue;
            if (shape==2) wave+=weight*(1-4*fabs(osc->phase-.5));
            else {
                double duty=shape==1?.25:.5;
                double falling=osc->phase-duty;if (falling<0) falling+=1;
                double pulse=(osc->phase<duty?1:-1)+gg_chip_blep(osc->phase,step)-gg_chip_blep(falling,step);
                wave+=weight*(pulse-(2*duty-1));
            }
        }
        osc->phase+=step;if (osc->phase>=1) osc->phase-=1;
        sum+=wave*osc->amplitude;
        total_amplitude+=osc->amplitude;
    }
    s->active_count=retained;
    /* Keep each note's envelope and reserve summed-peak headroom. The fast
     * input envelope also stops old analysis windows sustaining a muted chord. */
    double dynamics=fmin(1,sqrt(fmax(0,s->input_power))/fmax(s->analysis_rms,1e-6));
    double pulse_weight=shape_weights[1];
    double ceiling=.82/(1+.5*pulse_weight);
    double headroom=fmin(1,ceiling/fmax(total_amplitude,1e-9));
    double output=sum*dynamics*headroom;
    /* A gentle output reconstruction tone removes the brittle upper edge of
     * a pulse without extra buffering or removing its characteristic body. */
    s->output_low1+=s->output_step*(output-s->output_low1);
    s->output_low2+=s->output_step*(s->output_low1-s->output_low2);
    return s->output_low2;
}

static inline int gg_chiptune_voices(const GGChiptune *s,GGChiptuneVoice *voices,int capacity) {
    if (!s || !voices || capacity<=0) return 0;
    int count=s->selected_count<capacity?s->selected_count:capacity;
    memcpy(voices,s->selected,(size_t)count*sizeof(*voices));
    return count;
}

#endif
