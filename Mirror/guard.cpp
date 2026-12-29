// One child per user click. Never start a mirror from a heartbeat or a reconnect.
// stdin: 12 hex ticket + newline, then a dot every <= 1 s. stdout: "live\n".
// Only --mac-session adds the child PID and verified serial to that line.
// No shell, no forwarding port, no device settings changes and no global ADB shutdown.
#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <string>
#include <sys/socket.h>
#include <netinet/in.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>
extern char **environ;

namespace mirror {
using namespace std;
using Clock = chrono::steady_clock;
using namespace chrono_literals;
enum Code { Clean = 0, Missing = 20, Debug = 21, WrongDevice = 22, Refused = 23, Player = 24, Lost = 25 };
static volatile sig_atomic_t stopping;
static void interrupt(int) { stopping = 1; }
struct FD {
    int n = -1;
    explicit FD(int fd = -1): n(fd) {}
    FD(const FD&) = delete;
    FD& operator=(const FD&) = delete;
    FD(FD&& other) noexcept : n(other.n) { other.n = -1; }
    ~FD() { if (n >= 0) close(n); }
};
struct Child {
    pid_t pid = -1;
    Child(const Child&) = delete;
    Child& operator=(const Child&) = delete;
    Child() = default;
    bool launch(const string& path, const vector<string>& args) {
        vector<char*> argv{const_cast<char*>(path.c_str())};
        for (auto& a:args) argv.push_back(const_cast<char*>(a.c_str()));
        argv.push_back(nullptr);
        posix_spawn_file_actions_t files;
        posix_spawnattr_t attr;
        if (posix_spawn_file_actions_init(&files)) return false;
        if (posix_spawnattr_init(&attr)) { posix_spawn_file_actions_destroy(&files); return false; }
        pid_t child = -1;
        bool ok = !posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP) &&
                  !posix_spawnattr_setpgroup(&attr, 0);
        for (int i=0; i<3; ++i)
            ok = ok && !posix_spawn_file_actions_addopen(&files, i, "/dev/null",
                                                         i ? O_WRONLY : O_RDONLY, 0);
        ok = ok && !posix_spawn(&child,path.c_str(),&files,&attr,argv.data(),environ);
        posix_spawn_file_actions_destroy(&files);
        posix_spawnattr_destroy(&attr);
        if (ok) pid = child;
        return ok;
    }
    bool ended(int& status) {
        if (pid <= 0) return true;
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == 0 || (r < 0 && errno == EINTR)) return false;
        pid = -1;
        if (r < 0) status = -1;
        return true;
    }
    ~Child() {
        int status;
        if (ended(status)) return;
        kill(-pid, SIGTERM);
        for (int n=0; n<20; ++n) {
            if (ended(status)) return;
            usleep(15000);
        }
        kill(-pid, SIGKILL);
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    }
};

struct Session {
    Clock::time_point expiry = Clock::now() + 2200ms;
    int port = 5037;
    void check() {
        if (stopping) throw Clean;
        if (Clock::now() >= expiry) throw Lost;
        pollfd p{STDIN_FILENO, POLLIN, 0};
        if (poll(&p,1,0) > 0) {
            if (p.revents & (POLLHUP|POLLERR|POLLNVAL)) throw Clean;
            char b[64];
            ssize_t n = read(0,b,sizeof b);
            if (n <= 0 || any_of(b,b+n,[](char c){return c != '.';})) throw Clean;
            expiry = Clock::now()+2200ms;
        }
    }
    bool waitFor(int fd, short events, Clock::time_point end) {
        while (Clock::now()<end) {
            check();
            pollfd p{fd,events,0};
            if (poll(&p,1,45)>0) return (p.revents & events) != 0;
        }
        return false;
    }
    FD connectADB() {
        FD fd(socket(AF_INET,SOCK_STREAM,0));
        if (fd.n < 0 || fcntl(fd.n,F_SETFD,FD_CLOEXEC)<0 ||
            fcntl(fd.n,F_SETFL,O_NONBLOCK)<0) return FD();
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_port = htons(port);
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (connect(fd.n,reinterpret_cast<sockaddr*>(&a),sizeof a)<0) {
            if (errno != EINPROGRESS || !waitFor(fd.n,POLLOUT,Clock::now()+500ms)) return FD();
            int e = 0;
            socklen_t len = sizeof e;
            if (getsockopt(fd.n,SOL_SOCKET,SO_ERROR,&e,&len) || e) return FD();
        }
        return fd;
    }
    bool sendAll(int fd,const string& text) {
        auto end = Clock::now()+700ms;
        for (size_t i=0; i<text.size();) {
            if (!waitFor(fd,POLLOUT,end)) return false;
            auto n = write(fd,text.data()+i,text.size()-i);
            if (n<0 && (errno==EAGAIN || errno==EINTR)) continue;
            if (n<=0) return false;
            i += size_t(n);
        }
        return true;
    }
    string take(int fd,size_t len,chrono::milliseconds limit = 900ms) {
        string buf(len,'\0');
        auto end = Clock::now()+limit;
        for (size_t i=0; i<len;) {
            if (!waitFor(fd,POLLIN,end)) return {};
            auto n = read(fd,&buf[i],len-i);
            if (n<0 && (errno==EAGAIN || errno==EINTR)) continue;
            if (n<=0) return {};
            i += size_t(n);
        }
        return buf;
    }
    bool command(int fd,const string& req) {
        char size[5];
        snprintf(size,sizeof size,"%04x",unsigned(req.size()));
        return sendAll(fd,string(size)+req) && take(fd,4)=="OKAY";
    }
    vector<string> devices() {
        auto fd = connectADB();
        if (fd.n<0 || !command(fd.n,"host:devices")) throw Debug;
        auto count = take(fd.n,4);
        if (count.size()!=4 || count.find_first_not_of("0123456789abcdefABCDEF")!=string::npos)
            throw Debug;
        size_t size = strtoul(count.c_str(),nullptr,16);
        auto list = take(fd.n,size);
        vector<string> found;
        if (list.size()!=size) throw Debug;
        for (size_t i=0,j; i<list.size(); i=j+1) {
            j=list.find('\n',i);
            if (j==string::npos) throw Debug;
            auto line=list.substr(i,j-i);
            auto tab=line.find('\t');
            if (tab==string::npos || !tab || tab>255 || line.substr(tab)!="\tdevice") continue;
            string id=line.substr(0,tab);
            if (id.front()=='-' || id.find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.:-[]%")!=string::npos)
                continue;
            if (find(found.begin(),found.end(),id)!=found.end() || found.size()>=16) throw WrongDevice;
            found.push_back(id);
        }
        return found;
    }
    FD locate(const string& ticket,string& serial) {
        auto list = devices();
        if (list.empty()) throw Debug;
        for (const auto& id:list) {
            auto fd=connectADB();
            if (fd.n<0 || !command(fd.n,"host:transport:"+id) ||
                !command(fd.n,"localabstract:io.bolin.trackpadusb.m1."+ticket) ||
                !sendAll(fd.n,"P") || take(fd.n,1)!="R") continue;
            serial=id;
            return fd;
        }
        throw WrongDevice;
    }
    int run(const string& adb,const string& player,const string& ticket,bool macSession,bool native) {
        if (ticket.size()!=12 || ticket[0]>'3' ||
            ticket.find_first_not_of("0123456789abcdef")!=string::npos) return Refused;
        if (adb.empty() || player.empty() || adb[0]!='/' || player[0]!='/' ||
            access(adb.c_str(),X_OK) || access(player.c_str(),X_OK)) return Missing;
        unsetenv("ADB_SERVER_SOCKET");
        unsetenv("ANDROID_ADB_SERVER_PORT");
        unsetenv("ANDROID_ADB_SERVER_ADDRESS");
        unsetenv("ANDROID_SERIAL");
        unsetenv("SCRCPY_SERVER_PATH");
        setenv("ADB",adb.c_str(),1);
        check();
        if (connectADB().n<0) {
            Child server;
            if (!server.launch(adb,{"start-server"})) return Debug;
            int s;
            auto deadline=Clock::now()+5s;
            while (!server.ended(s)) {
                check();
                if (Clock::now()>deadline) return Debug;
                usleep(30000);
            }
            if (s) return Debug;
        }
        string id;
        FD phone = locate(ticket,id);
        if (!sendAll(phone.n,"M") || take(phone.n,1,4200ms)!="Y") return Refused;
        check();
        Child window;
        if (!native && !window.launch(player,{"--serial="+id,"--window-title=极简触控板 · Android 镜像",
                                    "--no-clipboard-autosync", "--no-power-on", "--no-audio"})) return Player;
        // The first '?' backgrounds the Android app. Catch immediate startup errors
        // before that ping, without assuming a particular scrcpy log format.
        auto startup = Clock::now()+350ms;
        while (!native && Clock::now()<startup) {
            check();
            int status;
            if (!native && window.ended(status)) return status==0 ? Clean : Player;
            pollfd stop[]={{phone.n,POLLIN,0},{STDIN_FILENO,POLLIN,0}};
            if (poll(stop,2,25)>0 && stop[0].revents) return Lost;
        }
        bool announced = false;
        while (true) {
            check();
            int status;
            if (!native && window.ended(status)) return status==0 ? Clean : Player;
            if (!sendAll(phone.n,"?") || take(phone.n,1,1100ms)!="!") return Lost;
            if (!announced) {
                check();
                if (!native && window.ended(status)) return status==0 ? Clean : Player;
                if (macSession) printf("live\t%ld\t%s\n",long(native ? getppid() : window.pid),id.c_str());
                else puts("live");
                fflush(stdout);
                announced=true;
            }
            pollfd stop[]={{phone.n,POLLIN,0},{STDIN_FILENO,POLLIN,0}};
            if (poll(stop,2,350)>0 && stop[0].revents) return Lost;
        }
    }
};
} // namespace mirror

int main(int argc,char** argv) {
    using namespace mirror;
    Session session;
#ifdef PAD_GUARD_TEST
    constexpr int required = 4;
#else
    constexpr int required = 3;
#endif
    // The native Mac client owns its decoder and surface. Keep the same
    // one-use ticket, heartbeat timeout and foreground requirements.
    bool native = argc==required+1 && !std::strcmp(argv[required],"--mac-native");
    bool macSession = native || (argc==required+1 && !std::strcmp(argv[required],"--mac-session"));
    if (argc!=required && !macSession) return Missing;
#ifdef PAD_GUARD_TEST
    session.port=std::atoi(argv[3]);
#endif
    signal(SIGPIPE,SIG_IGN);
    signal(SIGTERM,interrupt);
    signal(SIGINT,interrupt);
    setvbuf(stdin,nullptr,_IONBF,0);
    char line[14]{};
    pollfd p{0,POLLIN,0};
    if (poll(&p,1,2000)<=0 || !fgets(line,sizeof line,stdin) || line[12]!='\n') return Refused;
    try { return session.run(argv[1],argv[2],std::string(line,12),macSession,native); }
    catch (Code code) { return code; }
}
