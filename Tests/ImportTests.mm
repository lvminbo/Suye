#import "../Sources/CEFBridge/SuyeBridge.h"
#include <sqlite3.h>

int main() { @autoreleasepool {
  NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  NSString *html=@"<!DOCTYPE NETSCAPE-Bookmark-file-1><META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\"><DL><p><DT><H3>中文目录</H3><DL><p><DT><A HREF=\"https://example.com/?a=1&amp;b=2\">中文 &amp; English</A></DL><p><DT><A HREF=\"javascript:alert(1)\">unsafe</A></DL>";
  NSString *file=[dir stringByAppendingPathComponent:@"bookmarks.html"];
  [html writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
  NSError *error=nil; NSArray *bookmarks=PBReadBookmarks(file,&error);
  NSCAssert(bookmarks.count==1 && !error,@"Only supported bookmarks should import");
  NSCAssert([bookmarks[0][@"title"] isEqual:@"中文 & English"],@"HTML entities and Unicode must be preserved");
  NSCAssert([bookmarks[0][@"folder"] containsString:@"中文目录"],@"Bookmark hierarchy must be preserved");
  NSCAssert([bookmarks[0][@"url"] isEqual:@"https://example.com/?a=1&b=2"],@"URL entities must decode");
  NSString *nested=@"<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><DT><H3>A/B</H3><DL><DT><A HREF=\"https://example.com/first\">First</A><DT><H3>Empty</H3><DL></DL><DT><A HREF=\"https://example.com/last\">Last</A></DL></DL>";
  [nested writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
  NSArray *items=PBReadBookmarkItems(file,&error);
  NSCAssert(items.count==4 && [items[0][@"path"] isEqual:@[@"A/B"]],@"Folder names containing slash must remain one path component");
  NSCAssert(([items[2][@"path"] isEqual:@[@"A/B",@"Empty"]] && [items[2][@"url"] isEqual:@""]),@"Empty folders and mixed child ordering survive import");
  NSCAssert([items[3][@"url"] isEqual:@"https://example.com/last"],@"A sibling after an empty folder retains its parent");
  NSString *dbPath=[dir stringByAppendingPathComponent:@"History"];
  sqlite3 *db; sqlite3_open(dbPath.UTF8String,&db);
  sqlite3_exec(db,"CREATE TABLE urls(id INTEGER PRIMARY KEY,url TEXT,title TEXT);CREATE TABLE visits(url INTEGER,visit_time INTEGER);INSERT INTO urls VALUES(1,'https://example.com','Example');INSERT INTO visits VALUES(1,13344473600000000);INSERT INTO visits VALUES(1,13344473601000000);",nullptr,nullptr,nullptr);
  sqlite3_close(db);
  NSData *before=[NSData dataWithContentsOfFile:dbPath];
  NSArray *history=PBReadHistory(dbPath,&error);
  NSCAssert(history.count==2 && !error,@"Distinct visits to the same URL must be preserved");
  NSCAssert(fabs([history[0][@"time"] doubleValue]-1700000001)<0.01,@"Chromium timestamps must convert correctly");
  NSCAssert([before isEqual:[NSData dataWithContentsOfFile:dbPath]],@"Source data must remain unchanged");
  error=nil; NSArray *invalid=PBReadHistory(file,&error);
  NSCAssert(invalid==nil && error!=nil,@"Invalid input must not report success");
  [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
  puts("PASS: Unicode bookmarks, folder hierarchy, entity decoding, history timestamps, read-only source, invalid input");
} return 0; }
