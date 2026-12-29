// Included in Stream for the 0.52 guard. All ticks refer to completed hops.
private:
    struct Support { int tick=-100, origin=-100; };
    std::array<std::array<Support,3>,pitches> support{};
    void rememberStrong(const std::array<std::pair<double,int>,pitches>& scores,int a) {
        float maximum=0;
        for(int m=0;m<pitches;++m) maximum=std::max(maximum,harmonic.weight(m));
        if(maximum<=0) return;
        for(int m=3;m<pitches;++m) {
            if(scores[m].first<.63 || harmonic.weight(m)<.5f*maximum) continue;
            float old=0;
            for(int i=5;i<=15 && i<=anchor;++i) old=std::max(old,past(a+i)[m][2]);
            if(old>.45f) continue;
            auto& s=support[m];
            s[2]=s[1]; s[1]=s[0]; s[0]={tick,anchor};
        }
    }
    double recentScore(int m) const {
        Vector x{};
        int j=0;
        x[j++]=m;
        for(int d:{0,1,3,5,8,12,18,26})
            for(int i=0;i<3;++i) x[j++]=past(d)[m][i];
        for(int lo:{0,5,12}) {
            const int hi=lo==0?5:lo==5?12:23;
            std::array<float,pitches> context{};
            std::array<float,3> peaks{},sums{};
            int best=0;
            for(int d=lo;d<hi;++d) {
                const auto& row=past(d);
                if(row[m][1]>peaks[1]) best=d-lo;
                for(int i=0;i<3;++i) {
                    peaks[i]=std::max(peaks[i],row[m][i]);
                    sums[i]+=row[m][i];
                }
                for(int i=0;i<pitches;++i) context[i]=std::max(context[i],row[i][1]);
            }
            for(float v:peaks) x[j++]=v;
            for(float v:sums) x[j++]=v/(hi-lo);
            x[j++]=best;
            context[m]=0;
            auto sorted=context;
            std::sort(sorted.begin(),sorted.end());
            for(int i=pitches-4;i<pitches;++i) x[j++]=sorted[i];
            for(int offset:{-24,-19,-12,-7,-1,1,7,12,19,24}) {
                const int n=m+offset;
                x[j++]=(n>=0&&n<pitches)?context[n]:0;
            }
        }
        return freshModel.probability(x);
    }
public:
    std::array<unsigned long long,pitches> rivals{};
    std::array<int,pitches> latest{};
    void resetGuard() {
        history={};
        tick=-1;
        anchor=-100;
        strong=false;
        sent.fill(false);
        identity={};
        harmonic.reset();
        support={};
        latest.fill(0);
        rivals.fill(0);
    }
    void assessPairs() {
        rivals.fill(0);
        std::array<int,pitches> active{};
        int count=0;
        for(int m=3;m<pitches;++m) {
            for(int d=0;d<12 && d<=tick;++d) {
                if(!past(d)[m][0]) continue;
                latest[m]=tick-d;
                active[count++]=m;
                break;
            }
        }
        if(count<2) return;
        std::array<double,pitches> score{};
        for(int i=0;i<count;++i) score[active[i]]=recentScore(active[i]);
        for(int i=0;i<count;++i) {
            const int m=active[i];
            if(score[m]<.55) continue;
            for(int j=0;j<count;++j) {
                const int other=active[j];
                if(other==m || score[other]<.85 || std::abs(latest[m]-latest[other])>5) continue;
                for(auto s:support[other])
                    if(tick-s.tick<=8 && std::abs(s.origin-latest[m])<=5) rivals[m]|=1ULL<<other;
            }
        }
    }
