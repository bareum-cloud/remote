# 소스 꾸러미를 다른 저장소 안에 풀어도 상위 저장소의 커밋을 쓰지 않는다.
set(BAREUM_REVISION "source")
if(EXISTS "${CMAKE_CURRENT_LIST_DIR}/../.git")
  execute_process(COMMAND git rev-parse --verify HEAD
    WORKING_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}"
    OUTPUT_VARIABLE bareum_commit OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE bareum_status)
  if(bareum_status STREQUAL "0")
    string(SUBSTRING "${bareum_commit}" 0 12 BAREUM_REVISION)
  else()
    message(WARNING "커밋을 확인하지 못해 제품 버전에 source를 쓴다.")
  endif()
endif()

function(bareum_tests)
  add_executable(test_bareum_capture tests/test_bareum_capture.cpp)
  add_executable(test_bareum_diagnostics tests/test_bareum_diagnostics.cpp)
  add_executable(test_bareum_updates tests/test_bareum_updates.cpp)
  target_link_libraries(test_bareum_diagnostics PRIVATE host)
  target_link_libraries(test_bareum_updates PRIVATE host)
  tv_add_version_rc(test_bareum_updates "Version test" "test_bareum_updates" "test_bareum_updates.exe")
  foreach(test IN ITEMS test_bareum_capture test_bareum_diagnostics test_bareum_updates)
    target_compile_options(${test} PRIVATE /utf-8)
    add_test(NAME ${test} COMMAND ${test})
  endforeach()
endfunction()
