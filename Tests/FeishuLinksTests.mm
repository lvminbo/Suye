#include "../Sources/CEFBridge/FeishuLinks.h"
#include <cassert>

int main() {
  @autoreleasepool {
    NSString *bits=FeishuOrigin([NSURL URLWithString:@"https://bits.bytedance.net:443/review?test=1"]);
    assert(IsBitsChatOrigin(bits,bits,bits));
    for(NSString *other in @[@"http://bits.bytedance.net",@"https://bits.bytedance.net:444",
                             @"https://other.example",@"https://sub.bits.bytedance.net",@"https://bits.bytedance.net.other.example",
                             @"https://user@bits.bytedance.net"]) {
      NSString *origin=FeishuOrigin([NSURL URLWithString:other]);
      assert(!IsBitsChatOrigin(origin,bits,bits));
      assert(!IsBitsChatOrigin(bits,origin,bits));
      assert(!IsBitsChatOrigin(bits,bits,origin));
    }
    assert(!IsBitsChatOrigin(bits,nil,bits));

    NSString *document=@"https://team.feishu.cn/docx/test";
    for(NSString *host in @[@"applink.feishu.cn",@"applink.larksuite.com",@"applink.larkoffice.com"]) {
      for(NSString *route in @[@"/client/chat/open?openChatId=oc_test&position=12",
                                @"/client/chat/chatter/add_by_link?link_token=test%2Dtoken"]) {
        NSURL *https=[NSURL URLWithString:[NSString stringWithFormat:@"https://%@:443%@",host,route]];
        NSURL *client=FeishuChatAppLink(https,document,document,document,true);
        NSString *expected=[NSString stringWithFormat:@"lark://%@%@",host,route];
        assert([client.absoluteString isEqualToString:expected]);
        assert(!FeishuChatAppLink(https,document,document,document,false));
        assert(!FeishuChatAppLink(https,bits,document,document,true));
        assert(!FeishuChatAppLink(https,document,@"https://foreign.example",document,true));
        assert(!FeishuChatAppLink(https,document,document,@"https://feishu.cn.foreign.example",true));
        assert(!FeishuChatAppLink(https,document,nil,document,true));
      }
    }
    for(NSString *invalid in @[@"http://applink.feishu.cn/client/chat/open?openChatId=oc_test",
                               @"https://applink.feishu.cn.foreign.example/client/chat/open?openChatId=oc_test",
                               @"https://applink.feishu.cn:444/client/chat/open?openChatId=oc_test",
                               @"https://demo@applink.feishu.cn/client/chat/open?openChatId=oc_test",
                               @"https://applink.feishu.cn/client/chat/open?openChatId=oc_test#fragment",
                               @"https://applink.feishu.cn/client/chat/open?openId=user",
                               @"https://applink.feishu.cn/client/chat/open?openChatId=",
                               @"https://applink.feishu.cn/client/chat/open?openChatId=one&openChatId=two",
                               @"https://applink.feishu.cn/client/chat/chatter/add_by_link",
                               @"https://applink.feishu.cn/client/docs/open?openChatId=oc_test"]) {
      assert(!FeishuChatAppLink([NSURL URLWithString:invalid],document,document,document,true));
    }

    assert(IsBitsChatRoute([NSURL URLWithString:@"lark://applink.feishu.cn/client/chat/open?openChatId=oc_test"]));
    assert(IsBitsChatRoute([NSURL URLWithString:@"lark://client/chat/oc_test"]));
    for(NSString *invalid in @[@"x-lark://client/chat/oc_test",@"lark://client/chat/",@"lark://client/calendar/oc_test",
                               @"lark://client/chat/oc_test/extra",@"lark://client/chat/%2e%2e",@"lark://client/chat/test%2Fextra",
                               @"lark://applink.feishu.cn/client/chat/open?openChatId=",
                               @"lark://applink.feishu.cn/client/chat/open?openChatId=a&openChatId=b",
                               @"lark://applink.feishu.cn.other.example/client/chat/open?openChatId=a",
                               @"lark://applink.feishu.cn:443/client/chat/open?openChatId=a",
                               @"lark://user@applink.feishu.cn/client/chat/open?openChatId=a",
                               @"lark://applink.feishu.cn/client/docs/open?openChatId=a"]) {
      assert(!IsBitsChatRoute([NSURL URLWithString:invalid]));
    }
  }
}
