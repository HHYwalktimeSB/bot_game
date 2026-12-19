#include "motor_session.hpp"
#include <filesystem>
#include <fstream>
#include <iostream>

#ifdef _WIN32
int wmain(int argc, wchar_t** argv) {
#else
int main(int argc, char** argv) {
#endif
    try {
        if (argc < 2) throw std::invalid_argument("expected guest path");
        bool debug = false, validate_only = false, collection_mode = false;
        for (int i = 2; i < argc; ++i) {
            const std::filesystem::path option(argv[i]);
            if (option == "--debug") debug = true;
            else if (option == "--validate") validate_only = true;
            else if (option == "--collection") collection_mode = true;
            else throw std::invalid_argument("unknown guest option");
        }
        std::ifstream file(std::filesystem::path(argv[1]), std::ios::binary | std::ios::ate);
        if (!file) throw std::runtime_error("cannot open guest");
        const auto size = file.tellg();
        if (size <= 0 || size > 1024 * 1024)
            throw std::runtime_error("WASM file must be between 1 byte and 1 MiB");
        std::vector<uint8_t> bytes(static_cast<size_t>(size));
        file.seekg(0);
        if (!file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(size)))
            throw std::runtime_error("cannot read guest");
        file.close();
        MotorSession session(bytes, collection_mode, debug);
        if (validate_only) return 0;
        for (std::string line; std::getline(std::cin, line);) {
            auto reply = session.request(line);
            std::cout << reply << std::endl;
            if (reply == "finished") break;
        }
    } catch (const std::exception& error) {
        std::cout << "error " << error.what() << std::endl;
        return 1;
    }
}


