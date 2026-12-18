cmake_minimum_required(VERSION 3.22.1)
project("uinput_gamepad" LANGUAGES CXX)

add_library(uinput_gamepad SHARED
    uinput_gamepad.cpp
)

target_compile_features(uinput_gamepad PRIVATE cxx_std_17)
target_compile_options(uinput_gamepad PRIVATE -Wall -Wextra -Werror -O2)

find_library(log-lib log)

target_link_libraries(uinput_gamepad
    ${log-lib}
)
