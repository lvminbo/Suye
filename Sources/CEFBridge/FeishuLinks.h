#pragma once
#import <Foundation/Foundation.h>

static NSString *FeishuOrigin(NSURL *url) {
  if(!url) return nil;
  NSURLComponents *components=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  NSString *host=components.host.lowercaseString;
  if(![components.scheme.lowercaseString isEqualToString:@"https"] || !host.length ||
     components.user || components.password || (components.port && components.port.unsignedIntegerValue>65535)) return nil;
  components.scheme=@"https"; components.host=host;
  if(components.port.integerValue==443) components.port=nil;
  components.path=@""; components.query=nil; components.fragment=nil;
  return components.string;
}

static NSString *FeishuTrustedDomain(NSURL *url) {
  NSString *host=url.host.lowercaseString;
  for(NSString *domain in @[@"feishu.cn",@"larksuite.com",@"larkoffice.com"]) {
    if([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]) return domain;
  }
  return nil;
}

static bool FeishuHasLinkParameter(NSURLComponents *link, NSString *name) {
  NSString *value=nil;
  for(NSURLQueryItem *item in link.queryItems) {
    if(![item.name isEqualToString:name]) continue;
    if(value || !item.value.length) return false;
    value=item.value;
  }
  return value.length>0;
}

static NSURL *FeishuChatAppLink(NSURL *url, NSString *source, NSString *frameOrigin, NSString *topOrigin, bool gesture) {
  if(!gesture || ![url.scheme.lowercaseString isEqualToString:@"https"] || url.user || url.password ||
     (url.port && url.port.integerValue!=443) || url.fragment) return nil;
  NSURLComponents *link=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  NSString *host=link.host.lowercaseString;
  if(![@[@"applink.feishu.cn",@"applink.larksuite.com",@"applink.larkoffice.com"] containsObject:host ?: @""]) return nil;
  NSString *path=link.percentEncodedPath;
  NSString *parameter=nil;
  if([path isEqualToString:@"/client/chat/open"]) parameter=@"openChatId";
  else if([path isEqualToString:@"/client/chat/chatter/add_by_link"]) parameter=@"link_token";
  if(!parameter || !FeishuHasLinkParameter(link,parameter)) return nil;

  for(NSString *origin in @[source ?: @"",frameOrigin ?: @"",topOrigin ?: @""]) {
    NSURL *page=[NSURL URLWithString:origin];
    if(!FeishuOrigin(page) || !FeishuTrustedDomain(page)) return nil;
  }
  // Match the desktop AppLink handoff while preserving the original query.
  link.scheme=@"lark";
  link.port=nil;
  return link.URL;
}

static bool IsBitsChatOrigin(NSString *origin, NSString *frameOrigin, NSString *topOrigin) {
  NSString *bits=@"https://bits.bytedance.net";
  return [origin isEqualToString:bits] && [frameOrigin isEqualToString:bits] && [topOrigin isEqualToString:bits];
}

static bool IsBitsChatRoute(NSURL *url) {
  if(![url.scheme.lowercaseString isEqualToString:@"lark"] || url.user || url.password || url.port || url.fragment) return false;

  NSURLComponents *link=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
  NSString *host=link.host.lowercaseString;
  NSString *path=link.percentEncodedPath;
  if([host isEqualToString:@"applink.feishu.cn"] && [path isEqualToString:@"/client/chat/open"])
    return FeishuHasLinkParameter(link,@"openChatId");
  NSString *prefix=@"/chat/";
  if(![host isEqualToString:@"client"] || ![path hasPrefix:prefix]) return false;
  NSString *chatID=[path substringFromIndex:prefix.length].stringByRemovingPercentEncoding;
  return chatID.length && ![chatID isEqualToString:@"."] && ![chatID isEqualToString:@".."] &&
    [chatID rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\?#%"]].location==NSNotFound;
}
