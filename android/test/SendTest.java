package app.airglass.sender;
import java.net.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;

public final class SendTest {
    public static void main(String[] args) throws Exception {
        byte[] data=Files.readAllBytes(Paths.get(args[0]));
        List<byte[]> frames=new ArrayList<>();
        Avc h=new Avc();
        int start=0;
        for(int i=1;i<data.length-5;i++) {
            if(data[i]==0 && data[i+1]==0 && data[i+2]==0 && data[i+3]==1 && (data[i+4]&31)==9) {
                frames.add(h.pack(Arrays.copyOfRange(data,start,i),false)); start=i;
            }
        }
        frames.add(h.pack(Arrays.copyOfRange(data,start,data.length),false));
        if(frames.size()!=30 || frames.get(0)[0]!=0x17) throw new AssertionError("Bad test input "+frames.size());
        try(Rtmp c=new Rtmp(new Socket("127.0.0.1",21936))) {
            c.open("127.0.0.1"); c.config(h.sps,h.pps);
            long t=System.nanoTime();
            for(int i=0;i<Integer.parseInt(args[1])*30;i++) {
                long stamp=i*1000L/30;
                Thread.sleep(Math.max(0,stamp-(System.nanoTime()-t)/1000000));
                c.frame(frames.get(i%30),stamp);
                if(i%900==0) System.out.println("sent at "+stamp+" ms");
            }
        }
    }
}
