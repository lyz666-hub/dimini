allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

// media_store_plus 自身用 android-33 编译，但它依赖的库要求 34+，这里统一抬高
subprojects {
    afterEvaluate {
        if (name == "media_store_plus") {
            extensions.findByName("android")?.let { ext ->
                (ext as? com.android.build.gradle.BaseExtension)?.compileSdkVersion(34)
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
