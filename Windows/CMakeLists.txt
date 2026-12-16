cmake_minimum_required(VERSION 3.21)

file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../Info.plist" app_info)
string(REGEX MATCH "<key>CFBundleShortVersionString</key>[ \t\r\n]*<string>([0-9]+\\.[0-9]+(\\.[0-9]+)?)</string>" version_match "${app_info}")
if(NOT version_match)
    message(FATAL_ERROR "Could not read the release version from Info.plist")
endif()
project(NoCaps VERSION "${CMAKE_MATCH_1}" LANGUAGES CXX)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/../Info.plist")

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

if(MSVC)
    set(assertions_on /UNDEBUG)
    string(REGEX REPLACE "(^| )[/-]GR($| )" " " CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS}")
    string(REGEX REPLACE "(^| )[/-]EH[a-z-]+($| )" " " CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS}")
    string(REGEX REPLACE "(^| )[/-]O[12x]($| )" " " CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE}")
    string(REGEX REPLACE "(^| )[/-]Ob[012]($| )" " " CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE}")
    add_compile_options(
        $<$<COMPILE_LANGUAGE:CXX>:/W4>
        $<$<COMPILE_LANGUAGE:CXX>:/WX>
        $<$<COMPILE_LANGUAGE:CXX>:/permissive->
        $<$<COMPILE_LANGUAGE:CXX>:/utf-8>
        $<$<COMPILE_LANGUAGE:CXX>:/GR->
        $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release>>:/O1>)
else()
    set(assertions_on -UNDEBUG)
    add_compile_options(
        $<$<COMPILE_LANGUAGE:CXX>:-Wall>
        $<$<COMPILE_LANGUAGE:CXX>:-Wextra>
        $<$<COMPILE_LANGUAGE:CXX>:-Wpedantic>
        $<$<COMPILE_LANGUAGE:CXX>:-Werror>)
endif()

function(add_nocaps_checks target source)
    add_executable(${target} ${source})
    target_compile_options(${target} PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:${assertions_on}>
        $<$<AND:$<BOOL:${MSVC}>,$<COMPILE_LANGUAGE:CXX>>:/EHsc>)
    add_test(NAME ${target} COMMAND ${target})
endfunction()

enable_testing()
add_nocaps_checks(NoCapsChecks Tests.cpp)

if(WIN32)
    enable_language(RC)
    set(nocaps_ver_major "${PROJECT_VERSION_MAJOR}")
    set(nocaps_ver_minor "${PROJECT_VERSION_MINOR}")
    if("${PROJECT_VERSION_PATCH}" STREQUAL "")
        set(nocaps_ver_patch 0)
    else()
        set(nocaps_ver_patch "${PROJECT_VERSION_PATCH}")
    endif()
    file(CONFIGURE
        OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/NoCapsVersion.h"
        CONTENT [[#ifndef NOCAPS_VERSION_H
#define NOCAPS_VERSION_H
#define NOCAPS_FILE_VERSION @nocaps_ver_major@,@nocaps_ver_minor@,@nocaps_ver_patch@,0
#define NOCAPS_VERSION_STRING "@PROJECT_VERSION@"
#endif
]]
        @ONLY
        NEWLINE_STYLE LF)
    add_executable(NoCaps WIN32 main.cpp NoCaps.rc)
    set_source_files_properties(NoCaps.rc PROPERTIES OBJECT_DEPENDS
        "${CMAKE_CURRENT_BINARY_DIR}/NoCapsVersion.h;${CMAKE_CURRENT_SOURCE_DIR}/NoCaps.ico;${CMAKE_CURRENT_SOURCE_DIR}/NoCapsPaused.ico;${CMAKE_CURRENT_SOURCE_DIR}/NoCaps.manifest")
    add_nocaps_checks(NoCapsRemapperChecks main.cpp)
    target_include_directories(NoCaps PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}")
    foreach(target NoCaps NoCapsRemapperChecks)
        target_compile_definitions(${target} PRIVATE
            UNICODE _UNICODE WIN32_LEAN_AND_MEAN NOMINMAX
            _WIN32_WINNT=0x0A00 NOCAPS_VERSION=L"${PROJECT_VERSION}")
        target_link_libraries(${target} PRIVATE kernel32 user32 shell32 advapi32)
        if(MINGW)
            target_link_options(${target} PRIVATE -static)
        endif()
    endforeach()
    target_compile_definitions(NoCapsRemapperChecks PRIVATE NOCAPS_CHECKS)
    if(MSVC)
        target_compile_definitions(NoCaps PRIVATE
            $<$<CONFIG:Release,MinSizeRel>:NOCAPS_NO_CRT>)
        target_compile_options(NoCaps PRIVATE
            $<$<COMPILE_LANGUAGE:CXX>:/EHs-c->
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:/GL>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:/Gy>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:/Gw>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:/GF>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:/Zc:inline>)
        target_link_libraries(NoCaps PRIVATE
            $<$<CONFIG:Release,MinSizeRel>:libvcruntime.lib>
            $<$<CONFIG:Release,MinSizeRel>:libcmt.lib>)
        target_link_options(NoCaps PRIVATE
            /MANIFEST:NO
            /DYNAMICBASE
            /NXCOMPAT
            /DEPENDENTLOADFLAG:0x800
            $<$<CONFIG:Release,MinSizeRel>:/NODEFAULTLIB>
            $<$<CONFIG:Release,MinSizeRel>:/ENTRY:NoCapsEntry>
            $<$<CONFIG:Release,MinSizeRel>:/LTCG>
            $<$<CONFIG:Release,MinSizeRel>:/OPT:REF>
            $<$<CONFIG:Release,MinSizeRel>:/OPT:ICF>)
        if(CMAKE_SIZEOF_VOID_P EQUAL 8)
            target_link_options(NoCaps PRIVATE
                /HIGHENTROPYVA
                $<$<CONFIG:Release,MinSizeRel>:/INCLUDE:_load_config_used>)
        else()
            target_link_options(NoCaps PRIVATE
                $<$<CONFIG:Release,MinSizeRel>:/INCLUDE:__load_config_used>)
        endif()
    elseif(MINGW)
        target_compile_options(NoCaps PRIVATE
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:-Os>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:-ffunction-sections>
            $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Release,MinSizeRel>>:-fdata-sections>
            $<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions>
            $<$<COMPILE_LANGUAGE:CXX>:-fno-rtti>)
        target_link_options(NoCaps PRIVATE
            -municode
            -Wl,--dynamicbase
            -Wl,--nxcompat
            $<$<CONFIG:Release,MinSizeRel>:-Wl,--gc-sections>
            $<$<CONFIG:Release,MinSizeRel>:-s>)
        if(CMAKE_SIZEOF_VOID_P EQUAL 8)
            target_link_options(NoCaps PRIVATE -Wl,--high-entropy-va)
        endif()
    endif()
endif()
