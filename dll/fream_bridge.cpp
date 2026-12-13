#include "dll/fream_bridge.h"

#include <atomic>
#include <deque>
#include <mutex>
#include <thread>

#if defined(__WINDOWS__)
    typedef SOCKET fb_socket;
    #define FB_INVALID INVALID_SOCKET
    #define fb_close closesocket
#else
    #include <arpa/inet.h>
    #include <netinet/in.h>
    #include <netinet/tcp.h>
    #include <sys/socket.h>
    #include <unistd.h>
    typedef int fb_socket;
    #define FB_INVALID (-1)
    #define fb_close close
#endif

namespace fream_bridge {

static std::mutex lock;
static std::deque<Command> commands;
static fb_socket sock = FB_INVALID;
static std::string hello_line;
static std::atomic<bool> started{false};

// FREAM_BRIDGE = "<host>:<port>/<fream game id>".
static std::string bridge_env()
{
    const char *value = getenv("FREAM_BRIDGE");
    return value ? std::string(value) : std::string();
}

static std::string target()
{
    std::string value = bridge_env();
    size_t slash = value.find('/');
    return slash == std::string::npos ? std::string() : value.substr(0, slash);
}

static std::string game_id()
{
    std::string value = bridge_env();
    size_t slash = value.find('/');
    return slash == std::string::npos ? std::string() : value.substr(slash + 1);
}

bool active()
{
    return !target().empty() && !game_id().empty();
}

static uint64 parse_u64(const nlohmann::json &j, const char *key)
{
    if (!j.contains(key)) return 0;
    const auto &v = j[key];
    try {
        if (v.is_string()) return std::stoull(v.get<std::string>());
        if (v.is_number_unsigned()) return v.get<uint64>();
    } catch (...) {}
    return 0;
}

static bool send_line(fb_socket s, const std::string &line)
{
    size_t done = 0;
    while (done < line.size()) {
        int n = ::send(s, line.data() + done, (int)(line.size() - done), 0);
        if (n <= 0) return false;
        done += (size_t)n;
    }
    return true;
}

static fb_socket connect_to(const std::string &where)
{
    size_t colon = where.rfind(':');
    if (colon == std::string::npos) return FB_INVALID;
    std::string host = where.substr(0, colon);
    int port = atoi(where.substr(colon + 1).c_str());
    if (port <= 0 || port > 65535) return FB_INVALID;

    fb_socket s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == FB_INVALID) return FB_INVALID;
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons((unsigned short)port);
    if (inet_pton(AF_INET, host.c_str(), &addr.sin_addr) != 1 || connect(s, (sockaddr *)&addr, sizeof(addr)) != 0) {
        fb_close(s);
        return FB_INVALID;
    }
    int one = 1;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));
    return s;
}

static void handle_line(const std::string &line)
{
    nlohmann::json j = nlohmann::json::parse(line, nullptr, false);
    if (j.is_discarded() || !j.is_object() || !j.contains("t") || !j["t"].is_string()) return;
    Command c;
    c.type = j["t"].get<std::string>();
    c.from = parse_u64(j, "from");
    if (j.contains("join_token") && j["join_token"].is_string()) c.join_token = j["join_token"].get<std::string>();
    PRINT_DEBUG("Fream bridge: command %s", c.type.c_str());
    std::lock_guard<std::mutex> guard(lock);
    commands.push_back(c);
}

static void run(std::string where)
{
#if defined(__WINDOWS__)
    WSADATA wsa;
    WSAStartup(MAKEWORD(2, 2), &wsa);
#endif
    for (;;) {
        fb_socket s = connect_to(where);
        if (s == FB_INVALID) {
            std::this_thread::sleep_for(std::chrono::seconds(2));
            continue;
        }
        PRINT_DEBUG("Fream bridge: connected to %s", where.c_str());
        {
            std::lock_guard<std::mutex> guard(lock);
            sock = s;
            if (!hello_line.empty()) send_line(s, hello_line);
        }
        std::string pending;
        char buf[4096];
        for (;;) {
            int n = recv(s, buf, sizeof(buf), 0);
            if (n <= 0) break;
            pending.append(buf, (size_t)n);
            size_t nl;
            while ((nl = pending.find('\n')) != std::string::npos) {
                std::string line = pending.substr(0, nl);
                pending.erase(0, nl + 1);
                if (!line.empty()) handle_line(line);
            }
        }
        {
            std::lock_guard<std::mutex> guard(lock);
            sock = FB_INVALID;
        }
        fb_close(s);
        PRINT_DEBUG("Fream bridge: disconnected");
        std::this_thread::sleep_for(std::chrono::seconds(2));
    }
}

void start(uint64 user)
{
    if (!active() || started.exchange(true)) return;
    std::string where = target();
    nlohmann::json hello = {
        {"t", "hello"},
        {"protocol", 1},
        {"game", game_id()},
        {"emulator", "gbe_fork"},
        {"user", std::to_string(user)},
        {"capabilities", {"invite_dialog", "invite_sent", "invite_received", "join"}},
    };
    {
        std::lock_guard<std::mutex> guard(lock);
        hello_line = hello.dump() + "\n";
    }
    std::thread(run, where).detach();
}

void send(const nlohmann::json &event)
{
    if (!active()) return;
    std::string line = event.dump() + "\n";
    std::lock_guard<std::mutex> guard(lock);
    if (sock == FB_INVALID) return;
    send_line(sock, line);
}

bool poll(Command &out)
{
    std::lock_guard<std::mutex> guard(lock);
    if (commands.empty()) return false;
    out = commands.front();
    commands.pop_front();
    return true;
}

std::string make_token(uint64 lobby, const std::string &connect)
{
    if (!lobby && connect.empty()) return std::string();
    nlohmann::json token = {{"lobby", std::to_string(lobby)}, {"connect", connect}};
    return token.dump();
}

bool parse_token(const std::string &token, uint64 &lobby, std::string &connect)
{
    nlohmann::json j = nlohmann::json::parse(token, nullptr, false);
    if (j.is_discarded() || !j.is_object()) return false;
    lobby = parse_u64(j, "lobby");
    connect = (j.contains("connect") && j["connect"].is_string()) ? j["connect"].get<std::string>() : std::string();
    return lobby != 0 || !connect.empty();
}

}
