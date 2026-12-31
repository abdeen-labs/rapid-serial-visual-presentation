cmake_minimum_required(VERSION 3.22.1)
project(strobe_neutts LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(neutts REQUIRED CONFIG)

add_library(strobe_neutts SHARED strobe_neutts_jni.cpp)

target_link_libraries(strobe_neutts
    neutts::neutts
    log
)
