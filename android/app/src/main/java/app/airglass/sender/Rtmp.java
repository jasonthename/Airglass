package app.airglass.sender;

import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.concurrent.ThreadLocalRandom;

import static java.nio.charset.StandardCharsets.UTF_8;

/** Small video-only publisher for the paired MediaMTX receiver. */
final class Rtmp implements Closeable {
    private final Socket socket;
    private final DataInputStream in;
    private final DataOutputStream out;
    private int inputChunk = 128, outputChunk = 128, stream = 1;
    private final Map<Integer, Chunk> chunks = new HashMap<>();
    private volatile boolean closed;
    private static final class Chunk {
        int length, type, n;
        boolean extended;
        byte[] data;
    }
    Rtmp(Socket s) throws IOException {
        socket = s;
        socket.setTcpNoDelay(true);
        socket.setSoTimeout(6000);
        in = new DataInputStream(new BufferedInputStream(s.getInputStream(), 8192));
        out = new DataOutputStream(new BufferedOutputStream(s.getOutputStream(), 32768));
    }

    void open(String ip) throws IOException {
        byte[] c1 = new byte[1536];
        ThreadLocalRandom.current().nextBytes(c1);
        Arrays.fill(c1, 0, 8, (byte)0);
        out.writeByte(3); out.write(c1); out.flush();
        if (in.readUnsignedByte()!=3) throw new IOException("Unexpected RTMP version");
        byte[] server = new byte[1536];
        in.readFully(server); in.readFully(new byte[1536]);
        out.write(server); out.flush();
        send(2, 1, 0, 0, new byte[]{0,0,16,0});
        outputChunk = 4096;
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream a = new DataOutputStream(bytes);
        string(a,"connect"); number(a,1); a.writeByte(3);
        a.writeUTF("app"); string(a,"live");
        a.writeUTF("tcUrl"); string(a,"rtmp://"+ip+":1935/live");
        a.writeUTF("flashVer"); string(a,"FMLE/3.0");
        a.writeUTF("objectEncoding"); number(a,0);
        a.writeShort(0); a.writeByte(9);
        send(3,20,0,0,bytes.toByteArray());
        waitFor("_result",1);
        bytes.reset(); string(a,"createStream"); number(a,2); a.writeByte(5);
        send(3,20,0,0,bytes.toByteArray());
        DataInputStream result = waitFor("_result",2);
        int nil=result.readUnsignedByte();
        if ((nil!=5 && nil!=6) || result.readUnsignedByte()!=0 || (stream=(int)result.readDouble())<1)
            throw new IOException("Invalid stream ID");
        bytes.reset(); string(a,"publish"); number(a,3); a.writeByte(5);
        string(a,"airglass"); string(a,"live");
        send(4,20,stream,0,bytes.toByteArray());
        waitFor("onStatus",-1);
        socket.setSoTimeout(0);
        Thread monitor = new Thread(() -> {
            try { while (!closed) readMessage(); }
            catch (IOException e) { close(); }
        }, "RTMP control");
        monitor.setDaemon(true);
        monitor.start();
    }

    private static void number(DataOutputStream o,double n) throws IOException { o.writeByte(0); o.writeDouble(n); }
    private static void string(DataOutputStream o,String s) throws IOException { o.writeByte(2); o.writeUTF(s); }
    private int uint24() throws IOException { return (in.readUnsignedByte()<<16)|in.readUnsignedShort(); }
    private void put24(int v) throws IOException { out.writeByte(v>>>16); out.writeShort(v); }

    private DataInputStream waitFor(String name,int transaction) throws IOException {
        for(int i=0;i<100;i++) {
            Chunk msg=readMessage();
            if(msg.type!=20) continue;
            DataInputStream d=new DataInputStream(new ByteArrayInputStream(msg.data));
            if(d.readUnsignedByte()!=2) continue;
            String cmd=d.readUTF();
            if(cmd.equals("_error")) throw new IOException("Receiver rejected stream");
            if(!cmd.equals(name) || d.readUnsignedByte()!=0) continue;
            double response=d.readDouble();
            if(transaction>=0 && response!=transaction) continue;
            if(transaction<0 && !new String(msg.data,UTF_8).contains("NetStream.Publish.Start"))
                throw new IOException("Publishing denied");
            return d;
        }
        throw new IOException("Receiver did not confirm the stream");
    }

    private Chunk readMessage() throws IOException {
        for(;;) {
            int b=in.readUnsignedByte(), fmt=b>>>6, id=b&63;
            if(id<2 || (chunks.size()>=12 && !chunks.containsKey(id))) throw new IOException("Invalid channel");
            Chunk c=chunks.computeIfAbsent(id, k -> new Chunk());
            if(fmt<3) c.extended=uint24()==0xffffff;
            if(fmt<2) { c.length=uint24(); c.type=in.readUnsignedByte(); }
            if(fmt==0) in.readInt();
            if(c.extended) in.readInt();
            if(c.length<1 || c.length>65536) throw new IOException("Invalid control packet");
            if(c.n==0) c.data=new byte[c.length];
            int count=Math.min(c.length-c.n,inputChunk);
            if(count<=0 || c.data.length!=c.length) throw new IOException("Invalid chunk");
            in.readFully(c.data,c.n,count); c.n+=count;
            if(c.n<c.length) continue;
            c.n=0;
            if(c.type==1 && c.length==4) {
                inputChunk=ByteBuffer.wrap(c.data).getInt();
                if(inputChunk<=0) throw new IOException("Invalid chunk size");
            } else if(c.type==4 && c.length==6 && c.data[0]==0 && c.data[1]==6) {
                c.data[1]=7; send(2,4,0,0,c.data);
            }
            return c;
        }
    }

    private synchronized void send(int channel,int type,int sid,long ts,byte[] payload) throws IOException {
        if(closed) throw new EOFException();
        out.writeByte(channel);
        put24((int)Math.min(ts,0xffffff)); put24(payload.length); out.writeByte(type);
        out.writeInt(Integer.reverseBytes(sid));
        for(int p=0;p<payload.length;p+=outputChunk) {
            if(p!=0) out.writeByte(0xc0|channel);
            if(ts>=0xffffff) out.writeInt((int)ts);
            out.write(payload,p,Math.min(outputChunk,payload.length-p));
        }
        out.flush();
    }

    void config(byte[] sps, byte[] pps) throws IOException {
        if(sps.length<4 || pps.length<2) throw new IOException("Missing H.264 configuration");
        ByteArrayOutputStream data=new ByteArrayOutputStream();
        DataOutputStream d=new DataOutputStream(data);
        d.write(new byte[]{0x17,0,0,0,0,1,sps[1],sps[2],sps[3],-1,(byte)0xe1});
        d.writeShort(sps.length); d.write(sps); d.writeByte(1);
        d.writeShort(pps.length); d.write(pps);
        send(6,9,stream,0,data.toByteArray());
    }
    void frame(byte[] avc,long timeMs) throws IOException { send(6,9,stream,timeMs,avc); }
    void ping() throws IOException {
        byte[] msg=ByteBuffer.allocate(6).putShort((short)6).putInt((int)(System.nanoTime()/1000000)).array();
        send(2,4,0,0,msg);
    }
    boolean closed() { return closed || socket.isClosed(); }
    public void close() { closed=true; try { socket.close(); } catch(IOException ignored) {} }
}
