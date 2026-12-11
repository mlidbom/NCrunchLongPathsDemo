using Greetings;
using NUnit.Framework;

namespace Greetings.Tests.NUnit;

// This file's whole path is longer than 259 characters wherever the repository is cloned.
public class GreeterTests
{
    [Test] public void Greets_by_name() => Assert.That(Greeter.Greet("World"), Is.EqualTo("Hello, World!"));

    [Test] public void Greeting_ends_with_an_exclamation_mark() => Assert.That(Greeter.Greet("anyone"), Does.EndWith("!"));
}