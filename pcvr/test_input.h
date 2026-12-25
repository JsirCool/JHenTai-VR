// Included inside Reader so the test exercises the production hit-test code.
bool interactionTest(){
    using namespace DirectX;
    vr::SceneCamera camera;
    camera.update({-.032f,0,0},{.032f,0,0},.01f,true);
    for(int n=0;n<180;n++){
        float d=(n%2?1.f:-1.f)*.0012f;
        camera.update({-.032f+d,0,d},{.032f+d,0,d},1.f/90,false);
        if(fabsf(camera.center.x)>.00001f || fabsf(camera.center.z)>.00001f)return false;
    }
    for(int n=0;n<18;n++)camera.update({.048f,0,0},{.112f,0,0},1.f/90,false);
    if(camera.center.x<.076f || fabsf(camera.eye(1).x-camera.eye(0).x-.064f)>.00001f)return false;
    std::cout<<"Scene camera: tremor rejected, translation and IPD OK"<<std::endl;
    for(int hand:{0,1}){
        vr::PageTurn turns;
        XrVector2f sticks[2]{};
        for(XrVector2f d:{XrVector2f{-1,0},XrVector2f{0,-1},XrVector2f{1,0},XrVector2f{0,1}}){
            sticks[hand]=d;
            if(turns.poll(sticks,true)!=(d.x+d.y<0?1:-1)) return false;
            if(turns.poll(sticks,true)) return false;
            sticks[hand]={};
            if(turns.poll(sticks,true)) return false;
        }
        sticks[hand]={0,-1};
        if(turns.poll(sticks,false) || turns.poll(sticks,true)) return false;
    }
    std::cout<<"Both sticks: four directions, release and menu suppression OK"<<std::endl;
    vr::Dot pair[2];
    pair[0].visible=pair[1].visible=true;
    for(float hz:{72.f,90.f,120.f}){
        vr::Dot dot;dot.visible=true;
        for(int i=0;i<240;i++){
            float d=i%2?.002f:-.002f;
            dot.aim(.5f+d,.5f-d,1.6f,1/hz);
            if(fabsf(dot.x-.5f)>.0005f) return false;
        }
        for(int i=0;i<4;i++) dot.aim(.8f,.5f,1.6f,1/hz);
        if(dot.x<.79f) return false;
    }
    vr::Click test;
    if(test.poll(true,false,pair,false)!=0 || test.poll(true,true,pair,false)!=0 ||
       test.poll(false,true,pair,false)!=-1 || test.poll(false,false,pair,false)!=-1 ||
       test.poll(false,true,pair,false)!=1 || test.poll(true,true,pair,true)!=-1) return false;
    vr::Grab grab;
    auto probe=anchor;
    auto rest=anchor;
    grab.begin(0,rest,rest);
    float worst=0;
    for(int i=0;i<240;i++){
        auto shaking=rest;
        float sign=(i%2)?1.f:-1.f;
        shaking.position.x=sign*.002f;
        shaking.orientation=vr::rotation(XMQuaternionRotationRollPitchYaw(0,sign*.004f,0));
        float sizeTest=2,depthTest=1;
        grab.update(shaking,{},1.f/120,probe,sizeTest,depthTest);
        auto tip=vr::vec(probe.position)+XMVector3Rotate(XMVectorSet(0,0,-1,0),vr::quat(probe.orientation));
        worst=std::max(worst,fabsf(XMVectorGetX(tip)));
    }
    std::cout<<"Filtered 120 Hz synthetic tremor peak (mm): "<<worst*1000<<std::endl;
    if(worst>=.001f) return false;
    auto moved=rest;
    moved.position.x=.3f;
    for(int i=0;i<8;i++){
        float sizeTest=2,depthTest=1;
        grab.update(moved,{},1.f/120,probe,sizeTest,depthTest);
    }
    if(probe.position.x<.29f) return false;
    // Simulate a controller providing duplicate samples every other frame.
    // Measure velocity ripple after settling, including the projected edge.
    for(int rate:{72,90,120}){
        vr::Grab test;
        test.damping=.94f;
        test.begin(0,rest,rest);
        auto screen=rest;
        float previous=0,sum=0,peakLag=0;
        float dt=1.f/rate;
        for(int n=0;n<rate*2;n++){
            auto p=rest;
            p.position.x=.24f*(n/2*2)*dt;
            float width=2,dist=1;
            test.update(p,{},dt,screen,width,dist);
            if(n>=rate){
                float diff=(screen.position.x-previous)/dt-.24f;
                sum+=diff*diff;
                peakLag=std::max(peakLag,.24f*n*dt-screen.position.x);
            }
            previous=screen.position.x;
        }
        if(sqrtf(sum/rate)>.01f || peakLag>.016f)return false;
        std::cout<<"drag "<<rate<<" Hz rms speed error "<<sqrtf(sum/rate)<<" m/s lag "<<1000*peakLag<<" mm"<<std::endl;
    }
    grab.damping=0;
    XrPosef hand{{0,0,0,1},{0,0,0}};
    grab.begin(1,anchor,hand);
    hand.position={.1f,.2f,-.25f};
    float w=2,d=1.5f;
    grab.update(hand,{1,0},.05f,anchor,w,d);
    if(w<=2 || d!=1.5f || fabsf(anchor.position.z+.25f)>.0001f) return false;
    auto old=w;
    grab.update(hand,{0,-1},.05f,anchor,w,d);
    if(w!=old || d>=1.5f) return false;
    size={1600,900};
    for(float a:{0.f,1.2f}) for(float x:{.1f,.5f,.9f}){
        pair[0].x=x;pair[0].y=.3f;
        XrCompositionLayerQuad cursor{XR_TYPE_COMPOSITION_LAYER_QUAD};
        pair[0].place(cursor,space,anchor,w,16.f/9,d,.2f,a,false);
        auto aimPose=hand;
        auto dir=DirectX::XMVector3Normalize(vr::vec(cursor.pose.position)-vr::vec(hand.position));
        auto fwd=DirectX::XMVectorSet(0,0,-1,0);
        auto cross=DirectX::XMVector3Cross(fwd,dir);
        aimPose.orientation=vr::rotation(DirectX::XMQuaternionNormalize(DirectX::XMVectorSetW(cross,1-DirectX::XMVectorGetZ(dir))));
        pair[1].visible=false;
        if(!pointAt(pair[1],aimPose,w,d,.2f,a,.01f) || fabsf(pair[1].x-x)>.0001f || fabsf(pair[1].y-.3f)>.0001f) return false;
    }
    return true;
}
