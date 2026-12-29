// Included inside Stream. Keep one unfinished group and one report per pitch.
struct Evidence { int start=-100, end=-100; double value=0; };
std::array<std::array<Evidence,2>,pitches> last{};
std::array<int,pitches> published{};
int anchor=-100;
bool strong=false;

template<class Sink>
void merge(int m,int a,int route,double p,int hop,Sink sink) {
    int t=tick-a;
    bool fast=route!=0;
    last[m][fast]={t,tick,p};
    if(t-published[m]<9) return;
    const auto& other=last[m][!fast];
    bool paired=std::abs(t-other.start)<=5 && tick-other.end<=5;
    double weight=fast ? alpha : 1-alpha;
    double value=paired ? weight*p+(1-weight)*other.value : p;
    int start=t;
    if(!(fast && a==0 && p>=immediate)) {
        if((a<5 && (!paired || value<.76)) || value<minimumScore || (!paired && p<.68)) return;
        if(fast && paired) start=other.start;
    }
    published[m]=t;
    sink(Decision{m+35,route,a,(start+1LL)*hop-1,(tick+1LL)*hop,value});
}

template<class Sink>
void group(int a,int hop,Sink sink) {
    std::array<float,pitches> start{},sound{},voice{};
    std::array<int,pitches> rank{},peak{};
    for(int m=0;m<pitches;++m) {
        rank[m]=m;
        for(int i=0;i<=a+2;++i) {
            auto v=past(a+2-i)[m];
            if(v[1]>start[m]) {start[m]=v[1];peak[m]=i;}
            sound[m]=std::max(sound[m],v[2]);
            voice[m]=std::max(voice[m],v[0]);
        }
    }
    std::sort(rank.begin(),rank.end(),[&](int i,int j){
        return start[i]==start[j] ? i<j : start[i]>start[j];
    });
    for(int m=3;m<pitches;++m) {
        if(start[m]<.065f && sound[m]<.42f && !voice[m]) continue;
        auto x=features(m,a);
        x[64]=start[m]; x[65]=sound[m]; x[66]=voice[m];
        x[67]=sound[m]-past(a+5)[m][2];
        x[68]=peak[m];
        x[69]=std::find(rank.begin(),rank.end(),m)-rank.begin();
        for(int j=0;j<6;++j) x[70+j]=start[rank[j]];
        for(int j=0;j<4;++j) x[76+j]=m-rank[j];
        merge(m,a,0,dense.probability(x),hop,sink);
    }
}
