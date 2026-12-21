#pragma once
struct Refresh {
    bool enabled=false;
    PFN_xrGetDisplayRefreshRateFB current=nullptr;
    void request(XrInstance instance,XrSession session){
        if(!enabled){std::cout<<"refresh runtime"<<std::endl;return;}
        PFN_xrEnumerateDisplayRefreshRatesFB list=nullptr;
        PFN_xrRequestDisplayRefreshRateFB set=nullptr;
        xrGetInstanceProcAddr(instance,"xrEnumerateDisplayRefreshRatesFB",(PFN_xrVoidFunction*)&list);
        xrGetInstanceProcAddr(instance,"xrRequestDisplayRefreshRateFB",(PFN_xrVoidFunction*)&set);
        xrGetInstanceProcAddr(instance,"xrGetDisplayRefreshRateFB",(PFN_xrVoidFunction*)&current);
        uint32_t n{};
        if(!list || !set || XR_FAILED(list(session,0,&n,nullptr)) || !n) return;
        std::vector<float> rates(n);
        if(XR_FAILED(list(session,n,&n,rates.data()))) return;
        std::sort(rates.rbegin(),rates.rend());
        std::cout<<"available";
        for(float rate:rates) std::cout<<" "<<rate;
        std::cout<<std::endl;
        float hz=0;
        if(current) current(session,&hz);
        for(float rate:rates){
            if(rate>144.1f || rate<hz-.1f) continue;
            if(XR_SUCCEEDED(set(session,rate))){
                std::cout<<"refresh "<<rate<<std::endl;
                return;
            }
        }
    }
};
