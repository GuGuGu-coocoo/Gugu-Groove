// Fixed packet API. Keep N24's floating point options local to backend.cpp.
#pragma once
namespace n24port {
struct State;
struct Edge {int midi,on;};
struct View {
    float attack[51],ring[51];
    bool sounding[51];
    Edge events[102];
};
State* create(int sample_rate);
void reset(State*);
void destroy(State*);
int push(State*,const float*,View&);
}
