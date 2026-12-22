#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <stdbool.h>

static uint32_t prop(io_service_t s, CFStringRef key){
 CFTypeRef o=IORegistryEntryCreateCFProperty(s,key,kCFAllocatorDefault,0);
 uint32_t n=0;
 if(o&&CFGetTypeID(o)==CFNumberGetTypeID())CFNumberGetValue(o,kCFNumberSInt32Type,&n);
 if(o)CFRelease(o);return n;
}
static IOUSBDeviceInterface **device(io_service_t s){
 IOCFPlugInInterface **pl=NULL; IOUSBDeviceInterface **u=NULL; SInt32 score=0;
 if(IOCreatePlugInInterfaceForService(s,kIOUSBDeviceUserClientTypeID,kIOCFPlugInInterfaceID,&pl,&score)||!pl)return NULL;
 (*pl)->QueryInterface(pl,CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID),(LPVOID*)&u);(*pl)->Release(pl);return u;
}
static bool serial_matches(io_service_t s,const char *expected){
 CFTypeRef value=IORegistryEntryCreateCFProperty(s,CFSTR("USB Serial Number"),kCFAllocatorDefault,0);
 char buffer[256];bool matches=value&&CFGetTypeID(value)==CFStringGetTypeID()&&CFStringGetCString(value,buffer,sizeof(buffer),kCFStringEncodingUTF8)&&!strcmp(buffer,expected);
 if(value)CFRelease(value);return matches;
}
static io_service_t find(bool accessory,const char *serial){
 io_iterator_t it=0;io_service_t s, match=0; bool duplicate=false;
 if(IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(kIOUSBDeviceClassName),&it))return 0;
 while((s=IOIteratorNext(it))){
  uint32_t v=prop(s,CFSTR("idVendor")),p=prop(s,CFSTR("idProduct"));
  bool isAccessory=v==0x18d1&&(p==0x2d00||p==0x2d01);
  // Only the enrolled device can be switched. USB-port and mode numbers are transport details, not identity.
  bool good=v!=0x05ac && serial_matches(s,serial) && accessory==isAccessory;
  if(good&&!match)match=s;
  else {if(good)duplicate=true;IOObjectRelease(s);}
 }
 IOObjectRelease(it);if(duplicate&&match){IOObjectRelease(match);return 0;}return match;
}
static IOReturn control(IOUSBDeviceInterface **u, uint8_t type,uint8_t request,uint16_t index,void *data,uint16_t length,UInt32 *done){
 IOUSBDevRequest r={0};r.bmRequestType=type;r.bRequest=request;r.wIndex=index;r.wLength=length;r.pData=data;
 IOReturn e=(*u)->DeviceRequest(u,&r);if(done)*done=r.wLenDone;return e;
}
static int start(io_service_t s){
 IOUSBDeviceInterface **u=device(s);if(!u)return 3;
 IOReturn e=(*u)->USBDeviceOpen(u);bool opened=e==0;uint8_t version[2]={0};UInt32 done=0;
 if(!e)e=control(u,0xc0,51,0,version,2,&done);
 if(!e&&(done!=2||(!version[0]&&!version[1])))e=kIOReturnUnsupported;
 const char *info[]={"BolinLab","MacTrackpadUSBProbe","Minimal Trackpad","1",NULL,"BolinTrackpadAOA"};
 for(unsigned i=0;!e&&i<6;i++)if(info[i])e=control(u,0x40,52,i,(void*)info[i],(uint16_t)(strlen(info[i])+1),NULL);
 if(!e)e=control(u,0x40,53,0,NULL,0,NULL);
 if(opened)(*u)->USBDeviceClose(u);(*u)->Release(u);
 if(e){fprintf(stderr,"Accessory start error: 0x%08x\n",e);return 4;}
 fprintf(stderr,"Accessory re-enumeration requested\n");return 0;
}
static int read_accessory(io_service_t s,uint8_t hello[68]){
 IOUSBDeviceInterface **u=device(s);if(!u)return 5;
 IOUSBFindInterfaceRequest req={0xff,0xff,0,kIOUSBFindInterfaceDontCare};
 io_iterator_t it=0; IOReturn e=(*u)->CreateInterfaceIterator(u,&req,&it);
 (*u)->Release(u);
 if(e)return 6;
 io_service_t iface=IOIteratorNext(it);IOObjectRelease(it);if(!iface)return 7;
 IOCFPlugInInterface **pl=NULL;SInt32 score=0;
 e=IOCreatePlugInInterfaceForService(iface,kIOUSBInterfaceUserClientTypeID,kIOCFPlugInInterfaceID,&pl,&score);IOObjectRelease(iface);
 if(e||!pl)return 8;
 IOUSBInterfaceInterface182 **a=NULL;
 (*pl)->QueryInterface(pl,CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID182),(LPVOID*)&a);(*pl)->Release(pl);if(!a)return 9;
 e=(*a)->USBInterfaceOpen(a);bool opened=e==0;
 UInt8 n=0,in=0,out=0;
 if(!e)e=(*a)->GetNumEndpoints(a,&n);
 for(UInt8 i=1;!e&&i<=n;i++){
  UInt8 direction,num,transfer,interval;UInt16 packet;
  if(!(*a)->GetPipeProperties(a,i,&direction,&num,&transfer,&packet,&interval)&&transfer==kUSBBulk){
   if(direction==kUSBIn)in=i;else if(direction==kUSBOut)out=i;
  }
 }
 if(!e&&(!in||!out))e=kIOReturnUnsupported;

 if(!e){
  fprintf(stderr,"USB accessory pipe opened\n");
  uint8_t buf[16384+8]; size_t pending=0; bool talking=false;
  // Local transport status, never authorizes input. Only validated client frames mark a connection.
  uint8_t active[9]={0xf1};
  if(fwrite(active,1,9,stdout)!=9 || fflush(stdout))e=kIOReturnAborted;
  if(!e)while(getppid()!=1){
   if(!talking){e=(*a)->WritePipeTO(a,out,hello,68,1000,1800);
    if(e==kIOUSBTransactionTimeout)continue;if(e)break;
   }
   UInt32 n=16384;e=(*a)->ReadPipeTO(a,in,buf+pending,&n,1300,1800);
   if(e==kIOUSBTransactionTimeout){
    pending=0;
    if(talking){fprintf(stderr,"USB heartbeat expired; reconnecting\n");talking=false;
     uint8_t release[9]={0};if(fwrite(release,1,9,stdout)!=9||fflush(stdout))break;
    }
    continue;
   }
   if(e)break;
   if(n){
    // Never splice a stale partial USB packet onto an offline marker or a subsequent session.
    size_t total=pending+n, whole=total-total%9;
    pending=total-whole;
    if(whole){
     if(!talking)fprintf(stderr,"USB application data received\n");
     talking=true;
     if(fwrite(buf,1,whole,stdout)!=whole||fflush(stdout))break;
     if(pending)memmove(buf,buf+whole,pending);
    }
   }
  }
 }
 fprintf(stderr,"Accessory pipe closed: 0x%08x\n",e);
 if(opened)(*a)->USBInterfaceClose(a);(*a)->Release(a);return e?10:0;
}
int main(int argc,char **argv){
 if(argc!=3||!argv[2][0]||strlen(argv[2])>=256||(strcmp(argv[1],"connect")&&strcmp(argv[1],"identify"))){
  fprintf(stderr,"Usage: aoa-transport connect|identify ENROLLED-SERIAL\n");return 2;
 }
 const bool identify=!strcmp(argv[1],"identify");
 io_service_t acc=find(true,argv[2]);
 if(identify){
  io_service_t normal=acc?0:find(false,argv[2]);
  io_service_t s=acc?acc:normal;if(!s)return 3;
  printf("%s at port %08x\n",acc?"accessory":"normal",prop(s,CFSTR("locationID")));
  IOObjectRelease(s);return 0;
 }
 // Read enrollment before issuing any control request.
 uint8_t hello[68]={'P','A','D','2'};
 if(fread(hello+4,1,64,stdin)!=64){if(acc)IOObjectRelease(acc);return 11;}
 if(!acc){
  io_service_t s=find(false,argv[2]);
  if(!s){fprintf(stderr,"Enrolled Android USB device not present\n");return 3;}
  int r=start(s);IOObjectRelease(s);if(r)return r;
  for(int i=0;i<45&&!acc;i++){usleep(200000);acc=find(true,argv[2]);}
 }
 if(!acc){fprintf(stderr,"Accessory interface did not enumerate\n");return 4;}
 int r=read_accessory(acc,hello);IOObjectRelease(acc);return r;
}
