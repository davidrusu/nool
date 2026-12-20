cmake_minimum_required(VERSION 3.14)
project(NoolPlugin LANGUAGES CXX)

if(DEFINED ENV{LOGOS_MODULE_BUILDER_ROOT})
    include($ENV{LOGOS_MODULE_BUILDER_ROOT}/cmake/LogosModule.cmake)
else()
    message(FATAL_ERROR "LogosModule.cmake not found. Set LOGOS_MODULE_BUILDER_ROOT.")
endif()

file(READ "${CMAKE_CURRENT_SOURCE_DIR}/metadata.json" METADATA_JSON)
string(JSON MODULE_NAME GET ${METADATA_JSON} name)

# nool-host (bc04/host), a Rust static library the flake builds; NOOL_HOST_DIR holds
# lib/libnool_host.a and include/nool_host.h.
if(NOT DEFINED ENV{NOOL_HOST_DIR})
    message(FATAL_ERROR "NOOL_HOST_DIR is not set (the flake's preConfigure sets it).")
endif()
set(NOOL_HOST_DIR $ENV{NOOL_HOST_DIR})

logos_module(
    NAME ${MODULE_NAME}
    REP_FILE src/nool.rep
    SOURCES
        src/nool_backend.h
        src/nool_backend.cpp
        src/nool_pictures.cpp
    LINK_LIBRARIES
        ${NOOL_HOST_DIR}/lib/libnool_host.a
        ${CMAKE_DL_LIBS}
    INCLUDE_DIRS
        ${CMAKE_CURRENT_SOURCE_DIR}/src
        ${NOOL_HOST_DIR}/include
)
