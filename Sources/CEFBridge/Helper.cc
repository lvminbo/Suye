// Copyright (c) 2013 The Chromium Embedded Framework Authors. All rights reserved.
// Use of this source code is governed by the BSD-style license distributed in CEF-LICENSE.txt.
// CEF startup follows the upstream process_helper_mac example.
// CEF's license is distributed in SUYE.app/Contents/Resources/CEF-LICENSE.txt.
#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_process_message.h"
#include "include/cef_render_process_handler.h"
#include "include/cef_v8.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"
#include <map>
#include <string>
#include "BookmarkIdentity.h"
class BookmarkReply final : public CefV8Handler {
 public:
  explicit BookmarkReply(CefRefPtr<CefFrame> frame): frame_(frame) {}
  bool Execute(const CefString&,CefRefPtr<CefV8Value>,const CefV8ValueList& args,CefRefPtr<CefV8Value>&,CefString&) override {
    if(!frame_->IsValid() || !frame_->IsMain() || frame_->GetURL().ToString()!=SUYE_BOOKMARK_URL || args.size()!=1 || !args[0]->IsString()) return true;
    const auto json=args[0]->GetStringValue();
    if(json.length()>64*1024*1024) return true;
    auto message=CefProcessMessage::Create("Suye.Bookmarks.Reply"); message->GetArgumentList()->SetString(0,json);
    frame_->SendProcessMessage(PID_BROWSER,message); return true;
  }
 private: CefRefPtr<CefFrame> frame_; IMPLEMENT_REFCOUNTING(BookmarkReply);
};
class ContentColorReply final : public CefV8Handler {
 public:
  explicit ContentColorReply(CefRefPtr<CefFrame> frame): frame_(frame) {}
  bool Execute(const CefString&, CefRefPtr<CefV8Value>, const CefV8ValueList& args,
      CefRefPtr<CefV8Value>&, CefString&) override {
    if(args.size()!=1 || !args[0]->IsString() || !frame_->IsValid()) return true;
    auto rgb=args[0]->GetStringValue().ToString();
    if(rgb.size()!=6 || rgb.find_first_not_of("0123456789abcdefABCDEF")!=std::string::npos) return true;
    auto reply=CefProcessMessage::Create("Suye.ContentColor"); reply->GetArgumentList()->SetString(0,rgb);
    frame_->SendProcessMessage(PID_BROWSER,reply); return true;
  }
 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(ContentColorReply);
};
class SuyeRenderer final : public CefApp, public CefRenderProcessHandler {
 public:
  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }
  void OnContextCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefV8Context> context) override {
    if(frame->IsMain() && frame->GetURL().ToString()==SUYE_BOOKMARK_URL)
      context->GetGlobal()->SetValue("suyeBookmarksReply",CefV8Value::CreateFunction("suyeBookmarksReply",new BookmarkReply(frame)),static_cast<cef_v8_propertyattribute_t>(V8_PROPERTY_ATTRIBUTE_READONLY|V8_PROPERTY_ATTRIBUTE_DONTDELETE));
    if(frame->IsMain() && tracking_[browser->GetIdentifier()]) Track(browser,frame,context,true);
  }
  void OnContextReleased(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefV8Context>) override {
    if(frame->IsMain()) watches_.erase(browser->GetIdentifier());
  }
  void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override {
    watches_.erase(browser->GetIdentifier()); tracking_.erase(browser->GetIdentifier());
  }
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
      CefProcessId source, CefRefPtr<CefProcessMessage> message) override {
    if(source!=PID_BROWSER || !frame->IsMain()) return false;
    if(message->GetName()=="Suye.Bookmarks.Request") {
      if(frame->GetURL().ToString()!=SUYE_BOOKMARK_URL) return true;
      auto context=frame->GetV8Context(); if(!context || !context->Enter()) return true;
      auto function=context->GetGlobal()->GetValue("suyeBookmarksRequest");
      if(function && function->IsFunction()) function->ExecuteFunctionWithContext(context,context->GetGlobal(),{CefV8Value::CreateString(message->GetArgumentList()->GetString(0))});
      context->Exit(); return true;
    }
    if(message->GetName()=="Suye.TrackContentColor") {
      bool enabled=message->GetArgumentList()->GetBool(0); tracking_[browser->GetIdentifier()]=enabled;
      Track(browser,frame,frame->GetV8Context(),enabled); return true;
    }
    if(message->GetName()!="Suye.ReadColor") return false;
    auto context=frame->GetV8Context(); if(!context || !context->Enter()) return true;
    CefRefPtr<CefV8Value> value; CefRefPtr<CefV8Exception> exception;
    // Theme metadata first; otherwise sample visible CSS backgrounds. No page
    // text, images or URLs leave the renderer, just a validated RGB hex value.
    const char* script=R"JS((()=>{
      const canvas=document.createElement('canvas'); canvas.width=canvas.height=1;
      const ctx=canvas.getContext('2d',{willReadFrequently:true}); if(!ctx)return '';
      const rgb=(css)=>{if(!css||!CSS.supports('color',css))return null;ctx.clearRect(0,0,1,1);ctx.fillStyle=css;ctx.fillRect(0,0,1,1);const p=ctx.getImageData(0,0,1,1).data;return p[3]>180?[p[0],p[1],p[2]]:null};
      const hex=(c)=>c.map(n=>n.toString(16).padStart(2,'0')).join('');
      for(const meta of document.querySelectorAll('meta[name="theme-color"]')){if(meta.media&&!matchMedia(meta.media).matches)continue;const c=rgb(meta.content);if(c)return hex(c)}
      const colors=new Map();
      for(let y=0;y<6;y++)for(let x=0;x<8;x++){
        for(const el of document.elementsFromPoint((x+.5)*innerWidth/8,(y+.5)*innerHeight/6)){
          const c=rgb(getComputedStyle(el).backgroundColor); if(!c)continue;
          const key=hex(c), saturation=(Math.max(...c)-Math.min(...c))/255;
          const row=colors.get(key)||{c,score:0};row.score+=saturation>.12?2.5:0.25;colors.set(key,row);break;
        }
      }
      return [...colors.values()].sort((a,b)=>b.score-a.score).map(row=>hex(row.c))[0]||'';
    })())JS";
    bool ok=context->Eval(script,frame->GetURL(),0,value,exception);
    if(ok && value && value->IsString()) {
      auto reply=CefProcessMessage::Create("Suye.PageColor"); reply->GetArgumentList()->SetString(0,value->GetStringValue()); frame->SendProcessMessage(PID_BROWSER,reply);
    }
    context->Exit(); return true;
  }
 private:
  struct Watch { CefRefPtr<CefV8Context> context; CefRefPtr<CefV8Value> control; };
  std::map<int,bool> tracking_;
  std::map<int,Watch> watches_;
  void Track(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefV8Context> context, bool enabled) {
    if(!context || !context->IsValid() || !context->Enter()) return;
    int id=browser->GetIdentifier(); auto it=watches_.find(id);
    if(it==watches_.end() && enabled) {
      // The callback is held inside this closure, never exposed on window.
      // Observe CSS changes, not page text; only six RGB digits can leave V8.
      const char* script=R"JS((function(report){
        const canvas=document.createElement('canvas'); canvas.width=canvas.height=1;
        const ctx=canvas.getContext('2d',{willReadFrequently:true}); if(!ctx)return function(){};
        let timer=0, last='', active=true;
        const rgb=css=>{if(!css||!CSS.supports('color',css))return null;ctx.clearRect(0,0,1,1);ctx.fillStyle=css;ctx.fillRect(0,0,1,1);const p=ctx.getImageData(0,0,1,1).data;return p[3]>180?[p[0],p[1],p[2]].map(n=>n.toString(16).padStart(2,'0')).join(''):null};
        const sample=()=>{timer=0;if(!active)return;const colors=new Map();
          for(let y=0;y<4;y++)for(let x=0;x<5;x++){
            let color=null;for(const el of document.elementsFromPoint((x+.5)*innerWidth/5,(y+.5)*innerHeight/4)){color=rgb(getComputedStyle(el).backgroundColor);if(color)break}
            color=color||rgb(getComputedStyle(document.body||document.documentElement).backgroundColor)||rgb(getComputedStyle(document.documentElement).backgroundColor)||'ffffff';
            colors.set(color,(colors.get(color)||0)+1);
          }
          const color=[...colors.entries()].sort((a,b)=>b[1]-a[1])[0]?.[0];
          if(color&&color!==last){last=color;report(color)}
        };
        const queue=()=>{if(active&&!timer)timer=setTimeout(sample,150)};
        const observer=new MutationObserver(queue);
        observer.observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['style','class','data-theme','data-color-mode']});
        const events=['DOMContentLoaded','load','resize','scroll','transitionend','animationend'];
        for(const name of events)addEventListener(name,queue,{passive:true});
        const media=matchMedia('(prefers-color-scheme: dark)');media.addEventListener('change',queue);
        queue();
        return function(enabled){if(enabled){queue();return}active=false;clearTimeout(timer);observer.disconnect();for(const name of events)removeEventListener(name,queue);media.removeEventListener('change',queue)};
      }))JS";
      CefRefPtr<CefV8Value> factory; CefRefPtr<CefV8Exception> exception;
      if(context->Eval(script,frame->GetURL(),0,factory,exception) && factory && factory->IsFunction()) {
        CefV8ValueList args{CefV8Value::CreateFunction("reportRGB",new ContentColorReply(frame))};
        auto control=factory->ExecuteFunctionWithContext(context,context->GetGlobal(),args);
        if(control && control->IsFunction()) watches_[id]={context,control};
      }
      it=watches_.find(id);
    }
    if(it!=watches_.end()) {
      if(it->second.context->IsSame(context)) it->second.control->ExecuteFunctionWithContext(context,context->GetGlobal(),{CefV8Value::CreateBool(enabled)});
      if(!enabled) watches_.erase(it);
    }
    context->Exit();
  }
  IMPLEMENT_REFCOUNTING(SuyeRenderer);
};
int main(int argc, char* argv[]) {
  CefScopedSandboxContext sandbox;
  if (!sandbox.Initialize(argc, argv)) return 1;
  CefScopedLibraryLoader loader;
  if (!loader.LoadInHelper()) return 1;
  return CefExecuteProcess(CefMainArgs(argc, argv), new SuyeRenderer, nullptr);
}
