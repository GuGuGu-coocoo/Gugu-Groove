// A name is a separate proposal and must never fill unobserved strings.
struct ChordIdentity {
    bool delivered=false;
    int code=0;
    long long onset=0, observed=0;

    void update(const std::array<std::pair<double,int>,pitches>& scores,
                long long origin,long long available) {
        if(delivered) return;
        std::array<double,12> evidence{};
        for(int m=3;m<pitches;++m) {
            const double p=scores[m].first;
            if(p<.015) continue;
            double& x=evidence[(m+35)%12];
            x=1-(1-x)*(1-p);
        }
        std::array<int,12> order{};
        for(int i=0;i<12;++i) order[i]=i;
        std::sort(order.begin(),order.end(),[&](int i,int j) {
            return evidence[i]==evidence[j]? i<j:evidence[i]>evidence[j];
        });
        if(evidence[order[0]]<.63) return;
        for(int n=5;n>=3;--n) {
            const double in=evidence[order[n-1]],out=evidence[order[n]];
            if(in<.14 || out>.35 || out>.65*in) continue;
            int mask=0;
            for(int i=0;i<n;++i) mask|=1<<order[i];
            if(!chordTable[mask]) continue;
            code=chordTable[mask];
            onset=origin;
            observed=available;
            delivered=true;
            break;
        }
    }
};
