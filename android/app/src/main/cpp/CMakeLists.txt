cmake_minimum_required(VERSION 3.22.1)
project(nostalgia LANGUAGES CXX)
add_library(nostalgia SHARED nostalgia.cpp)
target_compile_features(nostalgia PRIVATE cxx_std_17)
# USearch v2.17.0, header only; use its built-in conversions on all ABIs.
target_include_directories(nostalgia PRIVATE vendor)
target_compile_definitions(nostalgia PRIVATE USEARCH_USE_FP16LIB=0)
set_target_properties(nostalgia PROPERTIES CXX_VISIBILITY_PRESET hidden)
