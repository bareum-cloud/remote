execute_process(COMMAND git rev-parse HEAD
  WORKING_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}"
  OUTPUT_VARIABLE bareum_commit OUTPUT_STRIP_TRAILING_WHITESPACE
  COMMAND_ERROR_IS_FATAL ANY)
string(SUBSTRING "${bareum_commit}" 0 12 BAREUM_REVISION)

function(bareum_tests)
  add_executable(test_bareum_capture tests/test_bareum_capture.cpp)
  add_executable(test_bareum_updates tests/test_bareum_updates.cpp)
  target_link_libraries(test_bareum_updates PRIVATE host)
  tv_add_version_rc(test_bareum_updates "Version test" "test_bareum_updates" "test_bareum_updates.exe")
  foreach(test IN ITEMS test_bareum_capture test_bareum_updates)
    target_compile_options(${test} PRIVATE /utf-8)
    add_test(NAME ${test} COMMAND ${test})
  endforeach()
endfunction()
