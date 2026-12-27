// <copyright file="test-build-task-unit-tests.wren" company="Soup">
// Copyright (c) Soup. All rights reserved.
// </copyright>

import "soup-test" for SoupTest, SoupTestPreprocessorOperation
import "../../test-build/tasks/test-build-task" for TestBuildTask
import "../assert" for Assert

class TestBuildTaskUnitTests {
	construct new() {
	}

	RunTests() {
		System.print("TestBuildTaskUnitTests.Scan_MSVC_ApprovedProcesses()")
		this.Scan_MSVC_ApprovedProcesses()
		System.print("TestBuildTaskUnitTests.Scan_Clang_NoApprovedProcesses()")
		this.Scan_Clang_NoApprovedProcesses()
		System.print("TestBuildTaskUnitTests.Build_MSVC_ApprovedProcesses()")
		this.Build_MSVC_ApprovedProcesses()
		System.print("TestBuildTaskUnitTests.Build_Clang_NoApprovedProcesses()")
		this.Build_Clang_NoApprovedProcesses()
	}

	Scan_MSVC_ApprovedProcesses() {
		this.Evaluate("MSVC", false)

		Assert.ListEqual(
			[
				"Scan ./tests/Tests.cpp: vctip.exe",
			],
			this.DescribeApproved())
		Assert.True(SoupTest.operations[0] is SoupTestPreprocessorOperation)
		Assert.Equal(
			"MSVC cl.exe starts it and exits without waiting for it. Turning off the Visual Studio telemetry setting does not prevent it.",
			SoupTest.operations[0].approvedProcesses[0]["Reason"])
	}

	Scan_Clang_NoApprovedProcesses() {
		this.Evaluate("Clang", false)

		Assert.ListEqual(
			[
				"Scan ./tests/Tests.cpp: ",
			],
			this.DescribeApproved())
	}

	Build_MSVC_ApprovedProcesses() {
		this.Evaluate("MSVC", true)

		Assert.ListEqual(
			[
				"MakeDir [./obj/tests/]: ",
				"MakeDir [./bin/tests/]: ",
				"MakeDir [./obj/tests/tests/]: ",
				"WriteFile [./obj/tests/SharedCompileArguments.rsp]: ",
				"./tests/Tests.cpp: vctip.exe",
				"./bin/tests/TestHarness: vctip.exe",
				"Copy [C:/other/Runtime.dll] -> [./bin/tests/Runtime.dll]: ",
				"Run Tests: ",
			],
			this.DescribeApproved())
	}

	Build_Clang_NoApprovedProcesses() {
		this.Evaluate("Clang", true)

		Assert.True(SoupTest.operations.count > 3)
		for (operation in SoupTest.operations) {
			Assert.Equal(0, operation.approvedProcesses.count)
		}
	}

	/// <summary>
	/// Run the task for a package with one test file, to scan it or to build it
	/// </summary>
	Evaluate(compiler, isScanned) {
		SoupTest.initialize()

		var activeState = SoupTest.activeState
		activeState["Clang"] = {
			"Version": "23.0.0",
			"Archiver": "/bin/ar",
			"CppCompiler": "/bin/clang",
			"CppScanner": "/bin/clang-scan-deps",
		}
		activeState["MSVC"] = {
			"ClToolPath": "C:/bin/cl.exe",
			"LinkToolPath": "C:/bin/link.exe",
			"LibToolPath": "C:/bin/lib.exe",
			"RCToolPath": "C:/bin/rc.exe",
			"MLToolPath": "C:/bin/ml64.exe",
		}
		activeState["Build"] = {
			"Architecture": "x64",
			"Compiler": compiler,
			"LanguageStandard": "CPP20",
			"SourceRootDirectory": "C:/source/",
			"TargetRootDirectory": "C:/target/",
			"ObjectDirectory": "obj/",
			"BinaryDirectory": "bin/",
		}

		SoupTest.sharedState["Build"] = {
			"RuntimeDependencies": [
				"C:/other/Runtime.dll",
			],
		}

		var globalState = SoupTest.globalState
		globalState["Recipe"] = { "Tests": {} }
		globalState["FileSystem"] = [
			{ "tests": [ "Tests.cpp" ] },
		]
		globalState["Dependencies"] = {
			"Tool": {
				"mwasplund|copy": {
					"SharedState": { "Build": { "RunExecutable": "/TARGET/copy.exe" } }
				},
				"mwasplund|mkdir": {
					"SharedState": { "Build": { "RunExecutable": "/TARGET/mkdir.exe" } }
				},
				"mwasplund|parse-modules": {
					"SharedState": { "Build": { "RunExecutable": "/TARGET/parse-modules.exe" } }
				},
			},
		}

		if (isScanned) {
			globalState["Preprocessors"] = [
				{
					"Title": "Scan ./tests/Tests.cpp",
					"Result": { "IsModule": false, "Imports": [] },
				},
			]
		}

		TestBuildTask.evaluate()
	}

	/// <summary>
	/// Get the title and the approved processes that were registered with Soup for each operation
	/// </summary>
	DescribeApproved() {
		return SoupTest.operations.map {|operation|
			var names = operation.approvedProcesses.map {|value| value["Name"] }
			return "%(operation.title): %(names.join(","))"
		}.toList
	}
}
