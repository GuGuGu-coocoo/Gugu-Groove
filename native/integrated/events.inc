// Included by the Windows control server. Messages are created on the
// analyzer thread. The hardware callback only hands over PCM packets.
static cJSON *integrated_notes(uint64_t bits) {
    int pitches[51], n=0;
    for (int i=0; i<51; ++i) if (bits & (UINT64_C(1)<<i)) pitches[n++]=i+38;
    return cJSON_CreateIntArray(pitches,n);
}

static void integrated_evidence(cJSON *p, const IntegratedFrame *f, double rate, bool pitch) {
    num(p,"integrated_edge",f->edge);
    if (f->blocked) { json_bool(p,"integrated_blocked",1); return; }
    char key[16];
    if (pitch) {
        cJSON *ownership=cJSON_AddObjectToObject(p,"ownership");
        for (int i=0; i<51; ++i) if (f->owner[i]) {
            snprintf(key,sizeof key,"%d",i+38);
            num(ownership,key,f->owner[i]);
        }
        if (f->have_view && (f->measured || !f->previous_blocked)) {
            cJSON *view=cJSON_AddArrayToObject(p,"u15");
            for (int i=0;i<5;++i) cJSON_AddItemToArray(view,integrated_notes(f->view[i]));
        }
    }
    if (f->absent) {
        cJSON *absent=cJSON_AddObjectToObject(p,"u23");
        for (int i=0;i<51;++i) if (f->absent & (UINT64_C(1)<<i)) {
            snprintf(key,sizeof key,"%d",i+38);
            json_bool(absent,key,1);
        }
    }
    if (f->pair_count) {
        cJSON *pairs=cJSON_AddObjectToObject(p,"u42");
        for (int i=0;i<f->pair_count;++i) {
            snprintf(key,sizeof key,"%d",f->pairs[i]);
            num(pairs,key,1);
        }
    }
    if (f->forecast || f->extra) num(p,"integrated_step",128./rate);
    if (f->forecast) {
        cJSON *history=cJSON_AddObjectToObject(p,"u44");
        for (int i=0;i<51;++i) if (f->forecast & (UINT64_C(1)<<i)) {
            snprintf(key,sizeof key,"%d",i+38);
            cJSON *entry=cJSON_AddArrayToObject(history,key);
            cJSON_AddItemToArray(entry,cJSON_CreateNumber(f->age[i]));
            cJSON_AddItemToArray(entry,cJSON_CreateBool((f->renewed>>i)&1));
        }
    }
    if (f->extra) {
        cJSON *obs=cJSON_AddArrayToObject(p,"u48");
        for (int j=0;j<2;++j) {
            cJSON *row=cJSON_CreateObject();
            cJSON_AddItemToArray(obs,row);
            uint64_t mask=j?f->extra:f->support;
            for (int i=0;i<51;++i) if (mask & (UINT64_C(1)<<i)) {
                snprintf(key,sizeof key,"%d",i+38);
                num(row,key,j?1:f->age[i]);
            }
        }
    }
}

static void emit_integrated(void *ctx, const IntegratedFrame *f, int epoch, double sample,
                     double available, double decision, double rate) {
    LaneContext *lane=ctx;
    if (!lane || !lane->server || available<sample) return;
    bool full=f->edge%512==0;
    // Keep native/revision -> worker attack -> current set order. A half-hop
    // pulse reuses the attack ID and cannot open an independent score event.
    for (int kind=0; kind<3; ++kind) {
        if (kind==0 && (!full || !f->starts)) continue;
        if (kind==1 && (f->edge%256==0 || !f->measured || !f->view[1] || f->previous_blocked)) continue;
        if (kind==2 && !full && (!f->held || f->previous_blocked)) continue;
        cJSON *msg=reply("joint_pitch_set");
        if (!msg) return;
        text(msg,"session_id",lane->server->session);
        num(msg,"lane",lane->lane);
        num(msg,"discontinuities",epoch);
        json_bool(msg,"gate_open",1);
        json_bool(msg,"stream_expert",1);
        num(msg,"sample_host_seconds",sample);
        num(msg,"source_host_seconds",sample);
        num(msg,"onset_host_seconds",sample-(kind==0 ? f->offset/rate : 0));
        num(msg,"pcm_available_host_seconds",available);
        num(msg,"available_host_seconds",available);
        num(msg,"decision_host_seconds",decision);
        integrated_evidence(msg,f,rate,kind==1);
        if (kind==0) cJSON_AddItemToObject(msg,"onset_notes",integrated_notes(f->starts));
        if (kind==1) json_bool(msg,"integrated_pulse",1);
        if (kind==2) {
            json_bool(msg,"presence_snapshot",1);
            cJSON_AddItemToObject(msg,"present_midis",integrated_notes(f->held));
        }
        send_lane_event(lane,msg);
        cJSON_Delete(msg);
    }
}
