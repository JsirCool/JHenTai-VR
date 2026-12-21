#define NOMINMAX
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdio>
#include <cmath>
#include <vector>
#include <algorithm>
#include <stdexcept>
#include <filesystem>
#include "ort/onnxruntime_c_api.h"

// Keep one session warm. Request = 518x518 RGBA; reply = 518x518 near-is-white R8.
int wmain(){
    _setmode(_fileno(stdin),_O_BINARY);
    _setmode(_fileno(stdout),_O_BINARY);
    try{
        wchar_t path[32768]{};
        GetModuleFileNameW(nullptr,path,32768);
        auto root=std::filesystem::path(path).parent_path();
        HMODULE ort=LoadLibraryExW((root/L"onnxruntime.dll").c_str(),nullptr,
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR|LOAD_LIBRARY_SEARCH_SYSTEM32);
        if(!ort) throw std::runtime_error("Cannot load ONNX Runtime");
        auto base=(decltype(&OrtGetApiBase))GetProcAddress(ort,"OrtGetApiBase");
        if(!base) throw std::runtime_error("Missing OrtGetApiBase");
        auto api=base()->GetApi(ORT_API_VERSION);
        if(!api) throw std::runtime_error("ORT version mismatch");
        auto check=[&](OrtStatus* e){
            if(e){std::runtime_error err(api->GetErrorMessage(e));api->ReleaseStatus(e);throw err;}
        };
        OrtEnv* env{};
        check(api->CreateEnv(ORT_LOGGING_LEVEL_ERROR,"DA3",&env));
        OrtSessionOptions* options{};
        check(api->CreateSessionOptions(&options));
        check(api->DisableMemPattern(options));
        check(api->SetSessionExecutionMode(options,ORT_SEQUENTIAL));
        check(api->SetIntraOpNumThreads(options,2));
        using DML=OrtStatus*(ORT_API_CALL*)(OrtSessionOptions*,int);
        auto dml=(DML)GetProcAddress(ort,"OrtSessionOptionsAppendExecutionProvider_DML");
        if(!dml) throw std::runtime_error("Missing DirectML");
        check(dml(options,0));
        OrtSession* session{};
        check(api->CreateSession(env,(root/L"da3.onnx").c_str(),options,&session));
        OrtMemoryInfo* mem{};
        check(api->CreateCpuMemoryInfo(OrtArenaAllocator,OrtMemTypeDefault,&mem));
        constexpr int N=518*518;
        std::vector<unsigned char> pixels(N*4),out(N);
        std::vector<float> rgb(3*N),disparity(N);
        const int64_t dims[]={1,3,518,518};
        const char* inputName="image";
        const char* outputName="depth";
        OrtValue* input{};
        check(api->CreateTensorWithDataAsOrtValue(mem,rgb.data(),rgb.size()*4,dims,4,ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,&input));
        const float mean[]={.485f,.456f,.406f},sd[]={.229f,.224f,.225f};
        while(fread(pixels.data(),1,pixels.size(),stdin)==pixels.size()){
            for(int i=0;i<N;i++) for(int c=0;c<3;c++)
                rgb[c*N+i]=(pixels[i*4+c]/255.f-mean[c])/sd[c];
            OrtValue* result{};
            check(api->Run(session,nullptr,&inputName,&input,1,&outputName,1,&result));
            float* z{};
            check(api->GetTensorMutableData(result,(void**)&z));
            for(int i=0;i<N;i++) disparity[i]=std::isfinite(z[i]) && z[i]>0 ? 1.f/z[i] : 0.f;
            api->ReleaseValue(result);
            auto sorted=disparity;
            std::sort(sorted.begin(),sorted.end());
            float lo=sorted[N/50],hi=sorted[N-1-N/50];
            for(int i=0;i<N;i++){
                float d=hi>lo+1e-6f?std::clamp((disparity[i]-lo)/(hi-lo),0.f,1.f):.5f;
                out[i]=(unsigned char)std::lround(d*255);
            }
            if(fwrite(out.data(),1,N,stdout)!=N) break;
            fflush(stdout);
        }
        api->ReleaseValue(input);api->ReleaseMemoryInfo(mem);api->ReleaseSession(session);
        api->ReleaseSessionOptions(options);api->ReleaseEnv(env);
    }catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());return 1;}
    return 0;
}
