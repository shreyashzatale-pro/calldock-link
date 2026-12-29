#include "../Mac/Parse.h"
#include <assert.h>
int main(void){
    Pair p;char n[32];
    char cfg[]="CD2 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789 2001:db8::1 192.168.0.10 fe80::1 usb=47612";
    assert(parsePair(cfg,&p)&&p.count==2 && p.usb==47612);
    assert(address("::1")==0 && address("127.0.0.1")==0 && address("fe80::1")==0);
    assert(address("255.255.255.255")==0 && address("192.168.1.10")==4 && address("2001:db8:32::17")==6);
    assert(!address("example.org") && !address("8.8.8.8") && !address("[2001:db8::1]:556"));
    assert(mobile("+91 98765-43210",n) && !strcmp(n,"+919876543210"));
    assert(mobile("6543210987",n) && !mobile("112",n) && !mobile("9999999999#",n));
    assert(!mobile("1234567890",n) && !mobile("9000000000\n",n) && !mobile("+9190000000000",n));
    unsigned long long v; int s,o;
    assert(frame("STATE 1 0 1",&v,&s,&o)&& v==1 && s==0 && o==1);
    assert(frame("STATE 101 1 0",&v,&s,&o)&&v==101&&s==1&&!o);
    assert(!frame("STATE 0 1 1",&v,&s,&o)&&!frame("STATE 1 8 0",&v,&s,&o));
    assert(!frame("STATE 1 2 5",&v,&s,&o)&&!frame("STATE 1 2 1xx",&v,&s,&o));
    char corrupt[]="CD2 xyz";
    assert(!parsePair(corrupt,&p));
    puts("Controller parsing checks passed.");
}
