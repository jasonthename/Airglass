package app.airglass.sender;

import java.io.*;
import java.util.*;

final class Avc {
    byte[] sps,pps;
    private static int prefix(byte[] data,int i) {
        if(i+2>=data.length || data[i]!=0 || data[i+1]!=0) return 0;
        if(data[i+2]==1) return 3;
        return i+3<data.length && data[i+2]==0 && data[i+3]==1 ? 4:0;
    }
    // Convert Android AVC access units to FLV length-prefixed NALs.
    byte[] pack(byte[] data,boolean key) throws IOException {
        ByteArrayOutputStream buf=new ByteArrayOutputStream(data.length+16);
        DataOutputStream d=new DataOutputStream(buf);
        d.write(new byte[]{0x27,1,0,0,0});
        int at=0;
        boolean picture=false, annex=prefix(data,0)!=0;
        while(at<data.length) {
            int end;
            if(annex) {
                at+=prefix(data,at); end=at;
                while(end<data.length && prefix(data,end)==0) end++;
            } else if(at==0 && (data[at]&31)!=0) {
                end=data.length;
            } else {
                if(data.length-at<4) throw new IOException("Truncated NAL");
                int n=((data[at]&255)<<24)|((data[at+1]&255)<<16)|((data[at+2]&255)<<8)|(data[at+3]&255);
                at+=4;
                if(n<=0 || n>data.length-at) throw new IOException("Invalid NAL size");
                end=at+n;
            }
            if(at==end) continue;
            int type=data[at]&31;
            if(type==7) sps=Arrays.copyOfRange(data,at,end);
            else if(type==8) pps=Arrays.copyOfRange(data,at,end);
            else if(type==1 || type==5 || type==6) {
                d.writeInt(end-at); d.write(data,at,end-at);
                if(type==5) key=true;
                if(type==1 || type==5) picture=true;
            }
            at=end;
        }
        if(!picture) return null;
        byte[] result=buf.toByteArray();
        if(key) result[0]=0x17;
        return result;
    }
}
