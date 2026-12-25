#pragma once
// 76-byte header, optional new R8 depth map, optional full RGBA frame.
#include <mutex>
#include <thread>
struct ClientPipe {
    HANDLE input=GetStdHandle(STD_INPUT_HANDLE);
    static constexpr DWORD bytes=76;
    UINT header[19]{},pending[19]{},config[19]{};
    std::vector<BYTE> nextMap,map;
    bool ready=false;
    ULONGLONG lastClick=0;
    bool singleDue(ULONGLONG now){
        if(!lastClick || now-lastClick<=480) return false;
        lastClick=0;
        return true;
    }
    bool doubleClick(ULONGLONG now){
        bool hit=lastClick && now-lastClick<=480;
        lastClick=hit?0:now;
        return hit;
    }
    DWORD received=0;
    Bitmap data;
    std::mutex lock;
    Bitmap next;
    bool closed=false;
    bool take(Bitmap& frame){
        std::lock_guard guard(lock);
        if(closed) throw std::runtime_error("JHenTai disconnected");
        if(!ready) return false;
        ready=false;
        std::swap(frame,next);
        memcpy(config,pending,bytes);
        map.clear();
        if(!nextMap.empty()) map.swap(nextMap);
        next.pixels.clear();
        return true;
    }
    void listen() noexcept {
      try {
        for(;;){
            DWORD n=0;
            bool metadata=received<bytes;
            DWORD total=metadata?bytes:bytes+DWORD(data.pixels.size());
            auto dest=metadata?reinterpret_cast<BYTE*>(header)+received:data.pixels.data()+(received-bytes);
            if(!ReadFile(input,dest,total-received,&n,nullptr)||!n)
                throw std::runtime_error("Incomplete frame");
            received+=n;
            if(received!=total) continue;
            if(metadata){
                if(!header[0]||!header[1]||header[0]>6144||header[1]>6144)
                    throw std::runtime_error("Invalid client frame");
                data.w=header[0]; data.h=header[1];
                if(header[17]){
                    if(header[17]!=1 && header[17]!=840 && header[17]!=841) throw std::runtime_error("Invalid map size");
                    std::vector<BYTE> depth(header[17]==841?840*840+384*384*2*32:header[17]==840?840*840:518*518);
                    for(DWORD pos=0;pos<depth.size();pos+=n){
                        if(!ReadFile(input,depth.data()+pos,DWORD(depth.size()-pos),&n,nullptr)||!n)
                            throw std::runtime_error("Incomplete depth map");
                    }
                    std::lock_guard guard(lock);
                    nextMap.swap(depth);
                }
                if(header[7]&4){
                    received=0;
                    std::lock_guard guard(lock);
                    if(!header[17] && ready && !(pending[7]&4)) continue;
                    next.w=data.w;next.h=data.h;
                    next.pixels.clear();
                    memcpy(pending,header,bytes);
                    ready=true;
                    continue;
                }
                data.pixels.resize(data.w*data.h*4);
            }else{
                received=0;
                std::lock_guard guard(lock);
                std::swap(next,data);
                memcpy(pending,header,bytes);
                ready=true;
            }
        }
      }catch(...){
        std::lock_guard guard(lock);
        closed=true;
      }
    }
    int previous=0;
    float x=.5f,y=.5f;
    void control(XrVector2f l,XrVector2f r,const XINPUT_GAMEPAD& g,float dt,int buttons,bool pointing=false){
        auto axis=[](float a){return copysignf(std::max(0.f,fabsf(a)-.19f)/.81f,a);};
        auto dx=axis(l.x)+axis(g.sThumbLX/32768.f), dy=axis(l.y)+axis(g.sThumbLY/32768.f);
        x=std::clamp(x+dx*fabsf(dx)*dt*.75f,.001f,.999f);
        y=std::clamp(y-dy*fabsf(dy)*dt*1.1f,.001f,.999f);
        float wheel=-dt*1150*(axis(r.y)+axis(g.sThumbRY/32768.f));
        if(pointing||dx||dy||wheel||previous!=buttons)
            std::cout<<"input "<<x<<" "<<y<<" "<<wheel<<" "<<buttons<<std::endl;
        previous=buttons;
    }
};
