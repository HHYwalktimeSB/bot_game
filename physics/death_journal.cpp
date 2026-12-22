#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/godot.hpp>
#include <cstdio>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

using namespace godot;

// Godot FileAccess.flush() alone does not request a device durability barrier.
// One game instance owns a slot. A handle is kept only until reload/checkpoint.
class DeathJournal : public RefCounted {
    GDCLASS(DeathJournal, RefCounted)
#ifdef _WIN32
    HANDLE file = INVALID_HANDLE_VALUE;
    static LPCWSTR wide(const Char16String &s) {
        return reinterpret_cast<LPCWSTR>(s.get_data());
    }
#else
    int file = -1;
    static bool sync_parent(const String &path) {
        int fd = ::open(path.get_base_dir().utf8().get_data(), O_RDONLY | O_DIRECTORY);
        if (fd < 0) return false;
        bool ok = ::fsync(fd) == 0;
        ::close(fd);
        return ok;
    }
#endif
public:
    ~DeathJournal() { close_log(); }
    void close_log() {
#ifdef _WIN32
        if (file != INVALID_HANDLE_VALUE) CloseHandle(file);
        file = INVALID_HANDLE_VALUE;
#else
        if (file >= 0) ::close(file);
        file = -1;
#endif
    }

    bool commit(const String &path, const PackedByteArray &frame) {
        if (frame.is_empty() || frame.size() > 0x7fffffff) return false;
#ifdef _WIN32
        if (file == INVALID_HANDLE_VALUE) {
            file = CreateFileW(wide(path.utf16()), GENERIC_WRITE, FILE_SHARE_READ,
                nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_WRITE_THROUGH, nullptr);
            LARGE_INTEGER zero{};
            if (file == INVALID_HANDLE_VALUE || !SetFilePointerEx(file, zero, nullptr, FILE_END))
                return false;
        }
        DWORD written = 0;
        return WriteFile(file, frame.ptr(), DWORD(frame.size()), &written, nullptr)
            && written == DWORD(frame.size()) && FlushFileBuffers(file);
#else
        if (file < 0) {
            file = ::open(path.utf8().get_data(), O_WRONLY | O_CREAT | O_APPEND, 0600);
            if (file < 0 || !sync_parent(path)) return false;
        }
        return ::write(file, frame.ptr(), frame.size()) == frame.size() && ::fsync(file) == 0;
#endif
    }

    // A checkpoint must reach stable storage before retiring its predecessor's log.
    static bool publish(const String &path) {
        String temp = path + String(".tmp");
#ifdef _WIN32
        auto src = temp.utf16();
        HANDLE h = CreateFileW(wide(src), GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (h == INVALID_HANDLE_VALUE) return false;
        bool synced = FlushFileBuffers(h);
        CloseHandle(h);
        return synced && MoveFileExW(wide(src), wide(path.utf16()),
            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
#else
        int fd = ::open(temp.utf8().get_data(), O_RDWR);
        if (fd < 0) return false;
        bool synced = ::fsync(fd) == 0;
        ::close(fd);
        return synced && ::rename(temp.utf8().get_data(), path.utf8().get_data()) == 0 && sync_parent(path);
#endif
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("commit", "path", "frame"), &DeathJournal::commit);
        ClassDB::bind_method(D_METHOD("close_log"), &DeathJournal::close_log);
        ClassDB::bind_static_method("DeathJournal", D_METHOD("publish", "path"), &DeathJournal::publish);
    }
};
void register_death_journal() { GDREGISTER_CLASS(DeathJournal); }
