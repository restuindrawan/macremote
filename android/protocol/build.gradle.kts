import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Everything that doesn't need Android: messages, encryption, the connection logic, gestures
// and the texts on the screens. Tested without a phone.
plugins {
    alias(libs.plugins.kotlin.jvm)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
        allWarningsAsErrors = true
    }
}

// The client that tools/interop-computer runs against a stand-in computer.
val interop: SourceSet by sourceSets.creating {
    compileClasspath += sourceSets.main.get().output
    runtimeClasspath += sourceSets.main.get().output
}
configurations[interop.implementationConfigurationName].extendsFrom(configurations.implementation.get(), configurations.api.get())
configurations[interop.runtimeOnlyConfigurationName].extendsFrom(configurations.runtimeOnly.get())

dependencies {
    api(libs.coroutines.core)
    implementation(libs.serialization.json)
    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)
    testRuntimeOnly(libs.junit.launcher)
}

tasks.test {
    useJUnitPlatform()
    val vectors = rootProject.layout.projectDirectory.file("../protocol/vectors.json").asFile
    inputs.file(vectors).withPathSensitivity(PathSensitivity.NONE)
    systemProperty("macremote.vectors", vectors.path)
}
