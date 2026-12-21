// Included inside Reader so the test exercises the production hit-test code.
bool interactionTest(){
    using namespace DirectX;
    vr::Dot pair[2];
    pair[0].visible=pair[1].visible=true;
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
