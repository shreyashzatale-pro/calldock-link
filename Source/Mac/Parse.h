#ifndef CD_PARSE_H
#define CD_PARSE_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <arpa/inet.h>
#include <stdint.h>
#include <ctype.h>

typedef struct {
    char token[65],pin[65],host[16][65];
    int count;
    unsigned usb;
} Pair;
static inline int address(const char *s){
    struct in6_addr v6;
    struct in_addr v4;
    if(!s || !*s || strlen(s)>60)return 0;
    if(inet_pton(AF_INET6,s,&v6)==1){
        return ((v6.s6_addr[0]&0xe0)==0x20 || (v6.s6_addr[0]&0xfe)==0xfc)?6:0;
    }
    if(inet_pton(AF_INET,s,&v4)==1) {
        uint32_t a=ntohl(v4.s_addr);
        if((a>>24)==10 || (a>>20)==0xac1 || (a>>16)==0xc0a8)return 4;
    }
    return 0;
}
static inline bool validHex(const char *s){
    return s && strlen(s)==64 && strspn(s,"0123456789abcdef")==64;
}
static inline bool parsePair(char *s,Pair *p){
    memset(p,0,sizeof(*p));
    char *ctx=NULL,*word=strtok_r(s," \r\n",&ctx);
    if(!word || strcmp(word,"CD2")) return false;
    char *token=strtok_r(NULL," \r\n",&ctx),*pin=strtok_r(NULL," \r\n",&ctx);
    if(!validHex(token)||!validHex(pin))return false;
    strcpy(p->token,token);strcpy(p->pin,pin);
    while((word=strtok_r(NULL," \r\n",&ctx)) && p->count<15){
        if(address(word))strcpy(p->host[p->count++],word);
        if(!strncmp(word,"usb=",4) && strlen(word)<10 && strspn(word+4,"0123456789")==strlen(word+4)){
            long port=strtol(word+4,NULL,10);
            if(port>=1024 && port<=65535)p->usb=(unsigned)port;
        }
    }
    return true;
}
static inline bool mobile(const char *s,char *out){
    int n=0;
    for(;s && *s;s++){
        if(strchr(" ()-",*s))continue;
        if(n>=13)return false;
        if(!isdigit((unsigned char)*s) && (*s!='+' || n))return false;
        out[n++]=*s;
    }
    out[n]=0;
    const char *digits=out;
    if(n==13 && !strncmp(out,"+91",3))digits+=3;
    return strlen(digits)==10 && digits[0]>='6' && digits[0]<='9' && strspn(digits,"0123456789")==10;
}
static inline bool frame(const char *s,unsigned long long *rev,int *state,int *out){
    char tail=0;
    if(!s || strncmp(s,"STATE ",6) || strlen(s)>36)return false;
    if(sscanf(s+6,"%llu %d %d%c",rev,state,out,&tail)!=3)return false;
    return *rev && *state>=-1 && *state<=3 && (*out==0 || *out==1);
}
#endif
