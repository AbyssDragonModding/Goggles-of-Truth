// Makes `c3c test` run before any module is translated: the test sources build and link with the project.
// Replace with real module tests as modules are translated (one test file per module, under test/<area>/).
module goggles::tests::build_smoke @test;

fn void test_sources_compile_and_run()
{
	assert(true, "the test runner itself works");
}
