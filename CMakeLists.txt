cmake_minimum_required(VERSION 3.24)
project(nool_backend VERSION 0.2.0 LANGUAGES CXX)

# nool_backend: the Qt-free C++20 backend of the HashWeb Basecamp app (sandbox placement).
# Built by module-builder's mkLogosUiLgxPackage, which passes LOGOS_GENERATED_DIR (this
# module's provider bindings); flake.nix passes LOGOS_CLIENTS_DIR (nool_module's client).

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(LogosSdk REQUIRED)
find_package(LogosViewModule REQUIRED)

set(LOGOS_GENERATED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/generated" CACHE PATH "Generated provider C++ bindings directory")
set(LOGOS_CLIENTS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/generated-clients" CACHE PATH "Generated client C++ bindings directory")
set(LOGOS_PLACEMENT "direct" CACHE STRING "Module placement (direct or hosted)")
option(LOGOS_SHARED_RUNTIME "Link liblogos_sdk dynamically" OFF)

add_library(nool_backend SHARED
    "${LOGOS_GENERATED_DIR}/nool_backend_module.cpp"
    src/backend/dag_layout.cpp
    src/backend/dag_levels.cpp
    src/backend/hub.cpp
    src/backend/module.cpp
)

target_include_directories(nool_backend PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src/backend"
    "${LOGOS_GENERATED_DIR}"
    "${LOGOS_CLIENTS_DIR}"
)

# Graphviz (the DAG view's layout), static: nix/graphviz-static.nix.
set(GRAPHVIZ_STATIC_DIR "" CACHE PATH "Prefix of a static graphviz build (nix/graphviz-static.nix)")
if(NOT GRAPHVIZ_STATIC_DIR)
    message(FATAL_ERROR "GRAPHVIZ_STATIC_DIR is required (flake.nix passes it)")
endif()
target_include_directories(nool_backend SYSTEM PRIVATE "${GRAPHVIZ_STATIC_DIR}/include")

target_link_libraries(nool_backend PRIVATE
    LogosViewModule::view_cbor
    "${GRAPHVIZ_STATIC_DIR}/lib/graphviz/libgvplugin_dot_layout.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/graphviz/libgvplugin_core.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/libgvc.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/libcgraph.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/libcdt.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/libpathplan.a"
    "${GRAPHVIZ_STATIC_DIR}/lib/libxdot.a"
)

target_compile_options(nool_backend PRIVATE
    -Wall -Wextra -Wpedantic -Werror
)

logos_configure_module_target(
    TARGET nool_backend
    EXPORTS_MAP "${LOGOS_GENERATED_DIR}/nool_backend.map"
    EXPORTS_EXP "${LOGOS_GENERATED_DIR}/nool_backend.exp"
    PLACEMENT "${LOGOS_PLACEMENT}"
)
