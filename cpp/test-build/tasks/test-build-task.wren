// <copyright file="test-build-task.wren" company="Soup">
// Copyright (c) Soup. All rights reserved.
// </copyright>

import "soup" for Soup, SoupTask
import "soup|build-utils:./build-operation" for BuildOperation
import "soup|build-utils:./glob" for Glob
import "soup|build-utils:./path" for Path
import "soup|build-utils:./set" for Set
import "soup|build-utils:./list-extensions" for ListExtensions
import "soup|build-utils:./map-extensions" for MapExtensions
import "soup|cpp-compiler:./approved-operation" for ApprovedOperation
import "soup|cpp-compiler:./build-arguments" for BuildArguments, BuildOptimizationLevel, BuildTargetType, SourceFile
import "soup|cpp-compiler:./build-engine" for BuildEngine
import "soup|cpp-compiler-clang:./clang-compiler" for ClangCompiler
import "soup|cpp-compiler-gcc:./gcc-compiler" for GCCCompiler
import "soup|cpp-compiler-msvc:./msvc-compiler" for MSVCCompiler

/// <summary>
/// The test build task that will run after the main build task
/// </summary>
class TestBuildTask is SoupTask {
	/// <summary>
	/// Get the run before list
	/// </summary>
	static runBefore { [] }

	/// <summary>
	/// Get the run after list
	/// </summary>
	static runAfter { [
		"BuildTask",
	] }

	static registerCompiler(name, factory) {
		if (__compilerFactory is Null) __compilerFactory = {}
		__compilerFactory[name] = factory
	}

	/// <summary>
	/// The Core Execute task
	/// </summary>
	static evaluate() {
		// Register default compilers
		TestBuildTask.registerCompiler("Clang", TestBuildTask.createClangCompiler)
		TestBuildTask.registerCompiler("GCC", TestBuildTask.createGCCCompiler)
		TestBuildTask.registerCompiler("MSVC", TestBuildTask.createMSVCCompiler)

		var activeState = Soup.activeState
		var sharedState = Soup.sharedState
		var globalState = Soup.globalState

		var isPass1 = !(globalState.containsKey("Preprocessors"))

		var recipe = globalState["Recipe"]
		var activeBuildTable = activeState["Build"]

		if (!recipe.containsKey("Tests")) {
			Fiber.abort("No Tests Specified")
		}

		var arguments = BuildArguments.new()

		// Load up the common build properties from the original Build table in the active state
		TestBuildTask.LoadBuildProperties(activeBuildTable, arguments)

		// Load the test properties
		var tests = recipe["Tests"]
		var filesystem = globalState["FileSystem"]
		var preprocessors = globalState["Preprocessors"]
		TestBuildTask.LoadTestBuildProperties(tests, filesystem, preprocessors, arguments)

		if (!isPass1) {
			// Load up the input build parameters from the shared build state as if
			// this is a dependency build
			var sharedBuildTable = sharedState["Build"]
			TestBuildTask.LoadDependencyBuildInput(sharedBuildTable, arguments)
		}

		// Load up the test dependencies build input to add extra test runtime libraries
		TestBuildTask.LoadTestDependencyBuildInput(globalState, arguments)

		// Update to place the output in a sub folder
		arguments.ObjectDirectory = arguments.ObjectDirectory + Path.new("tests/")
		arguments.BinaryDirectory = arguments.BinaryDirectory + Path.new("tests/")

		// Initialize the compiler to use
		var compilerName = activeBuildTable["Compiler"]
		Soup.info("Using Compiler: %(compilerName)")
		if (!__compilerFactory.containsKey(compilerName)) {
			Fiber.abort("Unknown compiler: %(compilerName)")
		}

		var compiler = __compilerFactory[compilerName].call(activeState)
		var buildEngine = BuildEngine.new(compiler)

		if (isPass1) {
			var preprocessorOperations = buildEngine.ExecutePass1(arguments)

			// Register the build operations
			for (operation in preprocessorOperations) {
				var approvedProcesses = ApprovedOperation.GetApprovedProcesses(operation)
				if (approvedProcesses.count > 0) {
					Soup.createPreprocessorOperation(
						operation.Title,
						operation.Executable.toString,
						operation.Arguments,
						operation.WorkingDirectory.toString,
						ListExtensions.ConvertFromPathList(operation.DeclaredInput),
						approvedProcesses)
				} else {
					Soup.createPreprocessorOperation(
						operation.Title,
						operation.Executable.toString,
						operation.Arguments,
						operation.WorkingDirectory.toString,
						ListExtensions.ConvertFromPathList(operation.DeclaredInput))
				}
			}
		} else {
			var buildResult = buildEngine.ExecutePass2(arguments)

			// Create the operation to run tests during build
			var title = "Run Tests"
			var program = buildResult.TargetFile
			var workingDirectory = arguments.TargetRootDirectory
			var runArguments = []

			// Ensure that the executable and all runtime dependencies are in place before running tests
			var inputFiles = []
			inputFiles = inputFiles + buildResult.RuntimeDependencies
			inputFiles.add(program)

			// The test should have no output
			var outputFiles = []

			var runTestsOperation = BuildOperation.new(
				title,
				workingDirectory,
				program,
				runArguments,
				inputFiles,
				outputFiles)

			// Run the test harness
			buildResult.BuildOperations.add(runTestsOperation)

			// Register the build operations
			for (operation in buildResult.BuildOperations) {
				var approvedProcesses = ApprovedOperation.GetApprovedProcesses(operation)
				if (approvedProcesses.count > 0) {
					Soup.createOperation(
						operation.Title,
						operation.Executable.toString,
						operation.Arguments,
						operation.WorkingDirectory.toString,
						ListExtensions.ConvertFromPathList(operation.DeclaredInput),
						ListExtensions.ConvertFromPathList(operation.DeclaredOutput),
						approvedProcesses)
				} else {
					Soup.createOperation(
						operation.Title,
						operation.Executable.toString,
						operation.Arguments,
						operation.WorkingDirectory.toString,
						ListExtensions.ConvertFromPathList(operation.DeclaredInput),
						ListExtensions.ConvertFromPathList(operation.DeclaredOutput))
				}
			}
		}

		Soup.info("Test Build Generate Done")
	}

	static createClangCompiler {
		return Fn.new { |activeState|
			var clang = TestBuildTask.CheckGet(activeState, "Clang")
			var version = TestBuildTask.CheckGet(clang, "Version")
			var archiverToolPath = Path.new(TestBuildTask.CheckGet(clang, "Archiver"))
			var cppCompilerToolPath = Path.new(TestBuildTask.CheckGet(clang, "CppCompiler"))

			var cppScannerToolPath = null
			if (clang.containsKey("CppScanner")) {
				cppScannerToolPath = Path.new(clang["CppScanner"])
			}

			return ClangCompiler.new(
				version,
				archiverToolPath,
				cppCompilerToolPath,
				cppScannerToolPath)
		}
	}

	static createGCCCompiler {
		return Fn.new { |activeState|
			var gcc = activeState["GCC"]
			var gccToolPath = Path.new(gcc["CppCompiler"])
			return GCCCompiler.new(
				gccToolPath)
		}
	}

	static createMSVCCompiler {
		return Fn.new { |activeState|
			var msvc = activeState["MSVC"]
			var clToolPath = Path.new(msvc["ClToolPath"])
			var linkToolPath = Path.new(msvc["LinkToolPath"])
			var libToolPath = Path.new(msvc["LibToolPath"])
			var rcToolPath = Path.new(msvc["RCToolPath"])
			var mlToolPath = Path.new(msvc["MLToolPath"])
			return MSVCCompiler.new(
				clToolPath,
				linkToolPath,
				libToolPath,
				rcToolPath,
				mlToolPath)
		}
	}

	static LoadBuildProperties(buildTable, arguments) {
		arguments.TargetArchitecture = buildTable["Architecture"]
		arguments.LanguageStandard = buildTable["LanguageStandard"]
		arguments.SourceRootDirectory = Path.new(buildTable["SourceRootDirectory"])
		arguments.TargetRootDirectory = Path.new(buildTable["TargetRootDirectory"])
		arguments.ObjectDirectory = Path.new(buildTable["ObjectDirectory"])
		arguments.BinaryDirectory = Path.new(buildTable["BinaryDirectory"])

		if (buildTable.containsKey("IncludeDirectories")) {
			arguments.IncludeDirectories = ListExtensions.ConvertToPathList(buildTable["IncludeDirectories"])
		}

		if (buildTable.containsKey("PlatformLibraries")) {
			arguments.PlatformLinkDependencies = ListExtensions.ConvertToPathList(buildTable["PlatformLibraries"])
		}

		if (buildTable.containsKey("LinkLibraries")) {
			arguments.LinkDependencies = ListExtensions.ConvertToPathList(buildTable["LinkLibraries"])
		}

		if (buildTable.containsKey("LibraryPaths")) {
			arguments.LibraryPaths = ListExtensions.ConvertToPathList(buildTable["LibraryPaths"])
		}

		if (buildTable.containsKey("PreprocessorDefinitions")) {
			arguments.PreprocessorDefinitions = buildTable["PreprocessorDefinitions"]
		}

		if (buildTable.containsKey("OptimizationLevel")) {
			arguments.OptimizationLevel = buildTable["OptimizationLevel"]
		} else {
			arguments.OptimizationLevel = BuildOptimizationLevel.None
		}

		if (buildTable.containsKey("GenerateSourceDebugInfo")) {
			arguments.GenerateSourceDebugInfo = buildTable["GenerateSourceDebugInfo"]
		} else {
			arguments.GenerateSourceDebugInfo = false
		}
	}

	static LoadTestBuildProperties(tests, filesystem, preprocessors, arguments) {
		var allowedPaths = []
		if (tests.containsKey("SourceInclude")) {
			// Fill in the info on existing source files
			allowedPaths = ListExtensions.ConvertToPathList(tests["Source"])
		} else {
			// Default to matching all C++ files under the tests directory
			allowedPaths.add(Path.new("./tests/**/*.cpp"))
		}

		// Expand the source from all discovered files
		Soup.info("Expand Source")
		arguments.SourceFiles = TestBuildTask.DiscoverCompileFiles(filesystem, Path.new(), preprocessors, allowedPaths)

		// Combine the include paths from the recipe and the system
		if (tests.containsKey("IncludePaths")) {
			arguments.IncludeDirectories = TestBuildTask.CombinePathListUnique(
				arguments.IncludeDirectories,
				ListExtensions.ConvertToPathList(tests["IncludePaths"]))
		}

		if (tests.containsKey("PlatformLibraries")) {
			arguments.PlatformLinkDependencies = TestBuildTask.CombinePathListUnique(
				arguments.PlatformLinkDependencies,
				ListExtensions.ConvertToPathList(tests["PlatformLibraries"]))
		}

		arguments.TargetName = "TestHarness"
		arguments.TargetType = BuildTargetType.Executable
	}

	static DiscoverCompileFiles(currentDirectory, workingDirectory, preprocessors, allowedPaths) {
		var files = []
		for (directoryEntity in currentDirectory) {
			if (directoryEntity is String) {
				var file = workingDirectory + Path.new(directoryEntity)
				Soup.info("Check File: %(file)")
				if (TestBuildTask.IsMatchAny(allowedPaths, file)) {
					files.add(TestBuildTask.CreateSourceInfo(file, preprocessors))
				}
			} else {
				for (child in directoryEntity) {
					var directory = workingDirectory + Path.new(child.key)
					Soup.info("Found Directory: %(directory)")
					var subFiles = TestBuildTask.DiscoverCompileFiles(child.value, directory, preprocessors, allowedPaths)
					ListExtensions.Append(files, subFiles)
				}
			}
		}

		return files
	}

	static IsMatchAny(allowedPaths, file) {
		for (allowedPath in allowedPaths) {
			if (Glob.IsMatch(allowedPath, file)) {
				return true
			}
		}

		return false
	}

	static CreateSourceInfo(file, preprocessors) {
		Soup.info("Found Source File: %(file)")

		var root = Path.new("./")
		var imports = []
		var module = null
		var isInterface = null
		var partition = null

		if (preprocessors) {
			var preprocessorResult = TestBuildTask.ResolvePreprocessorResult(file, preprocessors)
			var result = preprocessorResult["Result"]
			imports = result["Imports"]
			if (result["IsModule"]) {
				var name = result["Name"]
				var moduleValue = name.split(":")
				isInterface = result["IsInterface"]
				module = moduleValue[0]
				if (moduleValue.count == 2) {
					partition = moduleValue[1]
				}
			}
		}

		return SourceFile.new(
			file,
			root,
			module,
			isInterface,
			partition,
			imports)
	}

	static ResolvePreprocessorResult(file, preprocessors) {
		var preprocessorName = "Scan %(file)"

		Soup.info("Preprocessor: %(preprocessorName)")
		for (preprocessor in preprocessors) {
			if (preprocessor["Title"] == preprocessorName) {
				return preprocessor
			}
		}

		Fiber.abort("Preprocessor result missing for %(file)")
	}

	static LoadDependencyBuildInput(sharedBuildTable, arguments) {
		// Load the runtime dependencies
		if (sharedBuildTable.containsKey("RuntimeDependencies")) {
			arguments.RuntimeDependencies = TestBuildTask.CombinePathListUnique(
				arguments.RuntimeDependencies,
				ListExtensions.ConvertToPathList(sharedBuildTable["RuntimeDependencies"]))
		}

		// Load the link dependencies
		if (sharedBuildTable.containsKey("LinkDependencies")) {
			arguments.LinkDependencies = TestBuildTask.CombinePathListUnique(
				arguments.LinkDependencies,
				ListExtensions.ConvertToPathList(sharedBuildTable["LinkDependencies"]))
		}

		// Load the module references
		if (sharedBuildTable.containsKey("ModuleDependencies")) {
			arguments.ModuleDependencies = MapExtensions.ConvertToPathMap(sharedBuildTable["ModuleDependencies"])
		}
	}

	static LoadTestDependencyBuildInput(globalState, arguments) {
		if (globalState.containsKey("Dependencies")) {
			var dependenciesTable = globalState["Dependencies"]
			if (dependenciesTable.containsKey("Test")) {
				var testDependenciesTable = dependenciesTable["Test"]
				for (dependencyName in testDependenciesTable) {
					// Combine the core dependency build inputs for the core build task
					Soup.info("Combine Test Dependency: %(dependencyName.key)")
					var dependencyTable = dependencyName.value
					var dependencySharedStateTable = dependencyTable["SharedState"]

					if (dependencySharedStateTable.containsKey("Build")) {
						var dependencyBuildTable = dependencySharedStateTable["Build"]

						if (dependencyBuildTable.containsKey("ModuleDependencies")) {
							TestBuildTask.AddPathMapUnique(
								arguments.ModuleDependencies,
								MapExtensions.ConvertToPathMap(dependencyBuildTable["ModuleDependencies"]))
						}

						if (dependencyBuildTable.containsKey("RuntimeDependencies")) {
							arguments.RuntimeDependencies = TestBuildTask.CombinePathListUnique(
								arguments.RuntimeDependencies,
								ListExtensions.ConvertToPathList(dependencyBuildTable["RuntimeDependencies"]))
						}

						if (dependencyBuildTable.containsKey("LinkDependencies")) {
							arguments.LinkDependencies = TestBuildTask.CombinePathListUnique(
								arguments.LinkDependencies,
								ListExtensions.ConvertToPathList(dependencyBuildTable["LinkDependencies"]))
						}
					}
				}
			}
		}
	}

	static AddPathMapUnique(collection1, collection2) {
		for (value in collection2) {
			// Add the value from the second collection only if not present in the first
			if (!collection1.containsKey(value.key)) {
				collection1[value.key] = value.value
			}
		}
	}

	static CombinePathListUnique(collection1, collection2) {
		var valueSet = Set.new()
		for (value in collection1) {
			valueSet.add(value.toString)
		}
		for (value in collection2) {
			valueSet.add(value.toString)
		}

		return ListExtensions.ConvertToPathList(valueSet.list)
	}

	static MakeUnique(collection) {
		var valueSet = Set.new()
		for (value in collection) {
			valueSet.add(value.toString)
		}

		return ListExtensions.ConvertToPathList(valueSet.list)
	}

	static CheckGet(values, key) {
		if (!values.containsKey(key)) {
			Fiber.abort("Missing key: %(key) %(values)")
		}

		return values[key]
	}
}